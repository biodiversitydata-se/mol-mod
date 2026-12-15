--
-- Adds classifier and run options (e.g. cut_its:its2) to
-- api.annotation_overview, as read by ampliseq-config-generator.R. The new
-- columns are appended last, so that CREATE OR REPLACE works and existing
-- grants and the dependent view api.split_annotation_ds are kept.
--
-- Run once on an existing database (after `make backup`), from mol-mod/:
--   docker exec -i asv-db sh -c 'psql -U "$POSTGRES_USER" -d "$POSTGRES_DB"' \
--     < db/migrations/2026-12-annotation-overview-classifier.sql
--

\set ON_ERROR_STOP on
\set data_schema `echo ${DATA_SCHEMA:-public}`

BEGIN;

SET search_path TO :data_schema;

-- View definition copied from db/db-api-schema.sql
CREATE OR REPLACE VIEW api.annotation_overview
AS
SELECT ds.pid, ds.ipt_resource_id, ds.dataset_id, ds.in_bioatlas,
ta.annotation_target, split_part(ta.reference_db, ' (', 1) AS db,
split_part(ta.annotation_algorithm, ' (', 1) AS algo,
-- addsh runs alongside DADA2
string_agg(DISTINCT CASE
    WHEN ta.annotation_algorithm ~* 'sintax' THEN 'VSEARCH:sintax'
    WHEN ta.annotation_algorithm ~ '(DADA2|addsh)' THEN 'DADA2:assignTaxonomy'
END, ', ') AS classifier,
-- Run options recorded with each step, e.g. cut_its:its2
string_agg(DISTINCT substring(ta.annotation_algorithm from 'cut_its:\S+'), ', ') AS options
FROM dataset ds, sampling_event se, occurrence oc, taxon_annotation ta
WHERE ds.pid = se.dataset_pid
AND se.pid = oc.event_pid
AND oc.asv_pid = ta.asv_pid
AND ta.status = 'valid'
GROUP BY ds.pid, ds.ipt_resource_id, ds.dataset_id, ds.in_bioatlas,
ta.annotation_target, db, algo
ORDER BY annotation_target, dataset_id;

COMMIT;
