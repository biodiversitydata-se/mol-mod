# Data management

How a dataset goes from an uploaded file to a searchable, published dataset in
the ASV portal, and how imported data are maintained. Running the portal itself
is described in the main [README](../README.md).

## Overview

**New dataset**, in this order:
- [Preprocessing and annotation](#preprocessing-and-annotation): check and
  edit the uploaded file in R, annotate with ampliseq
- [Importing](#importing): dry-run locally, confirm changes with the provider,
  import on the server
- [IPT resource and handover](#ipt-resource-and-handover): create the IPT
  resource, prepare the agreement, email the provider
- [Archiving](#archiving): zip the upload and R scripts for reproducibility
- [Publishing in the IPT and GBIF](#publishing-in-the-ipt-and-gbif): signed
  agreement, finish metadata, publish, register
- [Going public in the ASV portal](#going-public-in-the-asv-portal): make the
  dataset searchable, update stats and BLAST database
- [Dataset exports](#dataset-exports): build the archive for the Download
  page, then tell the provider

**Maintaining imported data**
- [Edits after import](#edits-after-import): fix or replace a dataset,
  republish and re-export
- [Taxonomic updates](#taxonomic-updates): re-annotate ASVs and republish the
  affected datasets
- [Rebuilding the BLAST database](#rebuilding-the-blast-database)
- [Data deletions](#data-deletions)

**Background**
- [Target prediction filtering](#target-prediction-filtering): how ASVs not
  from the target gene are excluded
- [Non-natural settings](#non-natural-settings): flagging aquarium and
  mesocosm data

## New dataset

### Preprocessing and annotation

The portal emails the upload addresses (`UPLOAD_EMAIL`) when a file is
uploaded; the file is stored in the server's uploads volume. Its datasetID is
in the Study sheet. Uploaded files are processed with `scripts/processing/asv-input-processing.R`
(setup, helpers, checks and test data:
[`scripts/processing/README.md`](../scripts/processing/README.md)). Work in a
folder per dataset, outside the repository:

```
<datasetID>/
├── asv-input-processing-<YYMMDD>.R
├── input/      # uploaded file (name unchanged); later annotation.tsv, ASV_tax.*.tsv
├── ampliseq/   # params.yaml
└── output/     # <datasetID>.fasta, <datasetID>-adm.xlsx, <datasetID>-adm.tar.gz
```

1. Copy the script into the folder as `asv-input-processing-<YYMMDD>.R` and
   edit section 1.
2. **First pass:** source the script. It stops after section 11 and writes
   the fasta, `ampliseq/params.yaml` and `output/submission-checks.txt`.
3. **Review** the output and checks; record corrections in section 14 with
   `change_value()` or `record_change()` (applied in the second pass).
   Corrections that must affect the annotation (e.g. ASVs to exclude) go in
   section 1 or the input data instead.
4. **Annotate** on the HPC cluster (Arrhenius; open the shared ssh
   connection first, see the README), from the dataset folder:
   ```sh
   ampliseq-hpc.sh push     # copy params.yaml and fasta to the cluster
   ampliseq-hpc.sh start    # run ampliseq in a detached screen session
   ampliseq-hpc.sh status   # repeat until annotation.tsv is present
   ampliseq-hpc.sh fetch    # write input/annotation.tsv (and copy ASV_tax.*.tsv)
   ```
5. **Second pass:** source the script again. It writes
   `output/<datasetID>-adm.tar.gz`, `output/taxonomy-check.txt` and, if data
   were changed, `output/changes.txt`.

### Importing

```sh
make dry-import file=/path/to/<datasetID>-adm.tar.gz
make import file=/path/to/<datasetID>-adm.tar.gz
```
More options: `PARSER.add_argument` in `molmod/importer/importer.py`.

1. **Dry-run** locally; fix validation errors and
   [target-prediction conflicts](#target-prediction-filtering).
2. **Import** on the server after `make backup`; the import ends by printing
   the new pid. The provider is told about the changes in the handover email;
   if they object, correct the data in the database (see
   [Edits after import](#edits-after-import)). `make conflict-import`
   imports despite conflicts; the affected ASVs keep their existing
   annotation until a [taxonomic update](#taxonomic-updates).

### IPT resource and handover

In the [IPT](https://www.gbif.se/ipt/) (see the
[manual](https://ipt.gbif.org/manual/en/ipt/latest/)):

1. **Create three SQL data sources** (occurrence, emof, mixs) from the views
   `api.dwc_oc_occurrence`, `api.dwc_oc_emof` and `api.dwc_oc_mixs`:
   ```sql
   SELECT * FROM api.dwc_oc_occurrence
   WHERE dataset_pid = <pid> AND "datasetID" = '<datasetID>'
   ```
   The sources can be set up before the import with a placeholder pid.
2. **Create the resource**; short name = lowercase datasetID.
3. **Map the fields.** For 18S, do **not** map `kingdom` and `phylum`
   (worse name matching).
4. **Set basic metadata:** title = `datasetName`, licence CC-BY 4.0; on
   *Geographic*, *Taxonomic* and *Temporal Coverage* choose *Automatically
   infer from source data* and save; under *Citations* turn auto-generation on.
5. **Add the provider** as IPT user (*Manager without registration rights*),
   or, if they already have an account, as resource manager only.
6. **Prepare the data-sharing agreement:** fill in only the highlighted
   fields of the standard SBDI–GBIF Sweden agreement (dataset, organisation,
   licence, place and date, our signatory); never change its wording.
7. **Email the provider** (draft from `scripts/processing/handover-email-generator.R`,
   run from the dataset folder; it lists the changes in `output/changes.txt`)
   with the agreement attached. They check the changes, fill in the metadata
   and sign the agreement; their organisation must be a GBIF publisher.

### Archiving

Once the handover email is sent, move the dataset folder to `Imported/` and
zip `input/`, all `*.R` files and `params.yaml` (e.g. `ampliseq/params.yaml`):
```sh
scripts/processing/zip-ds.sh <datasetID>   # run from the folder containing Imported/
```
Copy the zip to the archive folder on the server (root-owned: copy it to
your home folder first, then `sudo cp`).

### Publishing in the IPT and GBIF

Only when the metadata is complete and the agreement is signed:

1. **Counter-sign and archive the agreement** following the current
   SBDI–GBIF Sweden routine for data-sharing agreements, and send the
   provider a copy.
2. **Finish the metadata:** end the description with:
   ```html
   <p>This dataset was published via the <a href="https://asv-portal.biodiversitydata.se/">SBDI ASV portal</a>.</p>
   ```
3. **Publish and register:** *Visibility → Public*, *Published Versions →
   Publish* (with a version note; review the report and DwC-A), then
   *Register*. Version notes can be edited later in the version history.
   The SBDI portal shows GBIF data, so nothing more is needed for it.

### Going public in the ASV portal

Once the dataset is published in GBIF, include it in BLAST, filter search,
About stats and the Download page:
```sh
make status pid=3 status=1 ipt=kth-2013-baltic-18s
make blastdb
```
`make status` also refreshes the materialised views, as `make stats` does.

### Dataset exports

Build the DwC-like zips for the Download page:
```sh
make export             # all datasets with in_bioatlas = TRUE
make export ds="1 4"    # specific datasets (pids)
```
The zip holds the database data and the current IPT EML; only the DOI comes
from GBIF. Re-export whenever a public dataset changes.

Then check:
- that the versions in each zip agree:
  ```sh
  docker exec -i asv-main python3 - /app/data-volumes/exports < scripts/audit-export-versions.py
  ```
  `scripts/fix-export-readme.py` rebuilds a README citation from the IPT EML.
- that the README has a DOI. `DOI: N/A` means the dataset was not yet
  registered or GBIF did not respond; re-export.

For a new dataset, tell the provider once the Download page serves it. From
the dataset folder:
```sh
Rscript <mol-mod>/scripts/processing/published-email-generator.R
```
writes `draft_published_email.eml` with links to the dataset in GBIF (DOI),
and the ASV portal.

## Maintaining imported data

The ASV portal and the IPT (and thereby GBIF and the SBDI portal) are not
synced automatically: republish in the IPT after changing public data. Dataset pids
are listed in `api.annotation_overview`.
`scripts/check-event-location.sql` lists events without country or complete
coordinates, which GBIF requires (run instructions in the file).

### Edits after import

Edit data directly in the database, not via the dataset's R script. For a
public dataset, then:
1. Republish in the IPT with a version note.
2. `make export ds="<pid>"` (and `make stats` / `make blastdb` if affected).
3. Log the change in the post-import edit log (one row per IPT version).

To **replace** a dataset:
1. [Delete](#data-deletions) it first; the importer keeps existing
   annotations of ASVs already in the database.
2. Import the new version with the same datasetID.
3. Update the IPT data sources to the new pid, run `make status`, republish
   and re-export.

### Taxonomic updates

`api.annotation_overview` shows reference database, ampliseq version and
classifier per dataset. To re-annotate the ASVs of a target gene tied to a
reference database:

1. **Export** the sequences:
   ```sh
   make fasta ref="SBDI-GTDB-R07-RS207-1" target="16S rRNA"
   ```
2. **Annotate** with [nf-core/ampliseq](https://nf-co.re/ampliseq), using
   `ampliseq-hpc.sh` with
   `AMPLISEQ_REMOTE_DIR=SBDI/asv-portal/annotation-updates`.
3. **Add target prediction fields** with
   `scripts/processing/reannotation-processing.R` (also applies PR2/COIDB
   corrections) or by hand from `scripts/processing/output/reannotation.xlsx`.
4. **Import** in maintenance mode (old annotations get `status='old'`):
   ```sh
   make backup
   make main
   make reannot file=/path/to/reannotation.xlsx
   ```
   Check the result in `api.annotation_overview`.
5. **Republish** with `scripts/ipt-update/batch-update-ipt.py` (resource IDs
   and version notes in `resources.tsv`; credentials in `.ipt.cred`). It only
   starts the publications: check `pub_info.tsv` and wait until all finish.
6. **Re-export** and finish:
   ```sh
   make export ds="<pids>"
   make blastdb
   make nomain
   make backup
   ```
7. **Check** the Download page.

### Rebuilding the BLAST database

```sh
make blastdb
```
Includes datasets with `in_bioatlas = TRUE` only. More options:
`PARSER.add_argument` in `blast-worker/blast_builder/blast_builder.py`.

### Data deletions

```sh
make delete      # or scripts/delete-dataset.sh
```
Then `make stats`, and `make blastdb` if the dataset was public.

## Background

### Target prediction filtering

All denoised sequences are imported; ASVs not predicted to derive from the
target gene are hidden from searches, results and IPT views. The prediction
can change at re-annotation. Before import, each ASV gets:
- `annotation_target`: target gene of the reference database (e.g.
  `16S rRNA`).
- `target_prediction`: `TRUE`/`FALSE`.
- `target_criteria`: e.g. `'Assigned kingdom OR barrnap-positive'` or
  `'None applied'` (set in section 1 of the R script).

At import, they are compared with existing annotations:

```
--	target	pred	pred	pred	pred
db	geneA	TRUE	FALSE	TRUE	FALSE
new	geneA	TRUE	TRUE	FALSE	FALSE
--	----	Ignore	Check	Check	Ignore

db	geneA	TRUE	FALSE	TRUE	FALSE
new	geneB	TRUE	TRUE	FALSE	FALSE
--	----	Check	Update	ignore	Ignore
```

"Update" is applied automatically. "Check" stops the import with a table of
affected ASVs (see [Importing](#importing) for `make conflict-import`).
Otherwise, incoming annotations of existing ASVs are ignored, so they need not
match the database. See `compare_annotations` in
`molmod/importer/importer.py`.

All views filter on:
```sql
WHERE ta.status::text = 'valid'
    AND ta.target_prediction = true
    AND ta.annotation_target::text = mixs.target_gene::text;
```
See `db/db-api-schema.sql`.

### Non-natural settings

Data from aquarium, mesocosm and similar experiments are flagged with
`degreeOfEstablishment` = `captive`
([DwC vocabulary](https://dwc.tdwg.org/doe/)) in the Samples sheet; leave it
empty for field samples. It is stored per event and exported in the
occurrence core. Also describe the setting in `env_local_scale` and
`samplingProtocol`.

Databases created before this column existed need
`db/migrations/2026-11-degree-of-establishment.sql` (run instructions in the
file).
