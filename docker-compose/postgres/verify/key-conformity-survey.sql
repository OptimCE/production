-- ===========================================================================
-- What the CWaPE's rules will say of the allocation keys already stored.
--
-- READ-ONLY: one SELECT in a read-only transaction. Meant to be run on
-- production BEFORE crm-backend starts evaluating keys, to know how many keys
-- will read "non-standard", and above all "invalid": an invalid key stays
-- visible and usable where it is, but cannot be edited until it is corrected.
--
--     docker compose -f docker-compose/docker-compose.yml --env-file docker-compose/.env \
--       exec -T postgres psql -U postgres -d crm_db < docker-compose/postgres/verify/key-conformity-survey.sql
--
-- The rules live in crm-backend (src/modules/keys/conformity/). This is a
-- one-off copy of them for a database whose crm-backend does not have them yet:
-- once it does, the app is right and this file is not. Same tolerances as
-- reference/key-rules.json: 0.1 point on a total, 0.02 point between two shares.
-- Only the communities regulated by the CWaPE: the others are not evaluated.
-- ===========================================================================
BEGIN READ ONLY;

WITH keys AS (
    SELECT k.id, k.name, k.id_community, c.name AS community
    FROM allocation_key k
    JOIN community c ON c.id = k.id_community
    WHERE c.regulator = 'BE-WAL-CWAPE'
), shares AS (
    SELECT i.id_key, i.id AS id_iteration, c.name, c.energy_allocated_percentage AS share,
           abs(c.energy_allocated_percentage + 1) < 1e-9 AS prorata
    FROM consumer c
    JOIN iteration i ON i.id = c.id_iteration
), iterations AS (
    SELECT i.id_key, i.id, i.number, i.energy_allocated_percentage AS share,
           sum(i.energy_allocated_percentage)
               OVER (PARTITION BY i.id_key ORDER BY i.number, i.id) AS released,
           s.participants, s.prorata, s.negative, s.total,
           CASE WHEN s.participants IS NULL              THEN NULL
                WHEN s.prorata = s.participants          THEN 'PRORATA'
                WHEN s.prorata > 0                       THEN 'MIXED'
                WHEN s.highest - s.lowest <= 0.000201    THEN 'EGALITARIAN'
                ELSE 'SPECIFIC' END AS type
    FROM iteration i
    LEFT JOIN (
        SELECT id_iteration,
               count(*)                                              AS participants,
               count(*) FILTER (WHERE prorata)                       AS prorata,
               count(*) FILTER (WHERE share < -1e-6 AND NOT prorata) AS negative,
               coalesce(sum(share) FILTER (WHERE NOT prorata), 0)    AS total,
               min(share) AS lowest, max(share) AS highest
        FROM shares GROUP BY id_iteration
    ) s ON s.id_iteration = i.id
), first_specific AS (
    SELECT DISTINCT ON (id_key) id_key, id FROM iterations WHERE type = 'SPECIFIC' ORDER BY id_key, number, id
), differing AS (
    -- Another specific iteration, and a participant whose share is not the first one's. A
    -- participant absent from an iteration counts for 0.
    SELECT DISTINCT i.id
    FROM iterations i
    JOIN first_specific f ON f.id_key = i.id_key AND f.id <> i.id
    CROSS JOIN LATERAL (
        SELECT name
        FROM shares
        WHERE id_iteration IN (i.id, f.id)
        GROUP BY name
        HAVING abs(coalesce(sum(share) FILTER (WHERE id_iteration = i.id), 0)
                 - coalesce(sum(share) FILTER (WHERE id_iteration = f.id), 0)) > 0.000201
    ) d
    WHERE i.type = 'SPECIFIC'
), reasons AS (
    SELECT k.id AS id_key, NULL::int AS number, 'NO_ITERATION' AS code, true AS invalid
        FROM keys k WHERE NOT EXISTS (SELECT 1 FROM iterations i WHERE i.id_key = k.id)
    UNION ALL
    SELECT id_key, NULL, 'TOO_MANY_ITERATIONS', true FROM iterations GROUP BY id_key HAVING count(*) > 3
    UNION ALL
    SELECT id_key, number, 'INJECTION_OUT_OF_RANGE', true FROM iterations
        WHERE share < -1e-6 OR (share > 0 AND released > 1.001)
    UNION ALL
    SELECT id_key, number, 'NO_PARTICIPANT', true FROM iterations WHERE participants IS NULL
    UNION ALL
    SELECT id_key, number, 'NEGATIVE_SHARE', true FROM iterations WHERE negative > 0
    UNION ALL
    SELECT id_key, number, 'FIXED_TOTAL_ABOVE_100', true FROM iterations WHERE total > 1.001
    UNION ALL
    SELECT id_key, number, 'MIXED_ITERATION', true FROM iterations WHERE type = 'MIXED'
    UNION ALL
    SELECT id_key, number, 'INJECTION_NOT_FULL', false FROM iterations WHERE share >= -1e-6 AND released < 0.999
    UNION ALL
    SELECT id_key, number, 'FIXED_TOTAL_BELOW_100', false FROM iterations
        WHERE type IN ('EGALITARIAN', 'SPECIFIC') AND total < 0.999
    UNION ALL
    SELECT i.id_key, i.number, 'SPECIFIC_SHARES_DIFFER', false FROM iterations i JOIN differing d ON d.id = i.id
)
SELECT CASE WHEN bool_or(r.invalid) THEN 'INVALID'
            WHEN count(r.code) > 0  THEN 'NON_STANDARD'
            ELSE 'STANDARD' END AS status,
       k.community, k.id, k.name,
       string_agg(r.code || coalesce(' (iteration ' || r.number || ')', ''), ', ' ORDER BY r.number NULLS FIRST, r.code)
           AS reasons
FROM keys k
LEFT JOIN reasons r ON r.id_key = k.id
GROUP BY k.id, k.name, k.community, k.id_community
ORDER BY min(CASE WHEN r.invalid THEN 0 WHEN r.code IS NOT NULL THEN 1 ELSE 2 END), k.id_community, k.id;

ROLLBACK;
