# SCD Type 1 & Type 2 Materializations Guide

* This documents how to use the custom materializations _scd1_ and _scd2_.

## Model Configuration

```
{{ 
    config(
        materialized="<scd1 | scd2>",
        sk_col="<surrogate key of the dimension table>",
        nk_col=["<natural key of the dimension tabl>"],
        change_cols=["<columns to monitor for change>"] or "all",
        exclude_cols=["<columns to exclude when monitoring changes>"]
    )
}}
```

## Sample Configurations

### 1. Monitor all columns

> This monitors the change on all non-natural key columns. Note that it is specified as string not a list.

```
{{ 
    config(
        materialized="scd1",
        sk_col="dim_contact_sk",
        nk_col=["contact_id"],
        change_cols="all"
    )
}}
```

### 2. Monitor a subset of columns

> This monitors the change on a subset of non-natural key columns. Note that it is specified as a list.

```
{{ 
    config(
        materialized="scd1",
        sk_col="dim_contact_sk",
        nk_col=["contact_id"],
        change_cols=["first_name", "last_name"]
    )
}}
```

### 3. Exclude a subset of columns

> This monitors the change on a subset of columns except the columns specified and the natural key(s). This is useful specially if the table is wide and you only want to exclude a subset of columns.

```
{{ 
    config(
        materialized="scd1",
        sk_col="dim_contact_sk",
        nk_col=["contact_id"],
        exclude_cols=["last_name"]
    )
}}
```

### 4. Using multiple natural keys

> Use a list of natural keys if you have a composite key or more than 1 column used as the natural key.

```
{{ 
    config(
        materialized="scd1",
        sk_col="dim_contact_sk",
        nk_col=["order_at", "created_at_ts"],
        change_cols="all"
    )
}}
```

---

#### Notes:
* For the **_sk_col_** config, it is recommended to use the name of the table followed by the suffix "_sk". i.e. dim_contact_sk
* For scd1 deletes: records that are in the target table but no longer in the source will be retained and will have their column **_record_deleted_at_ts_** populated.
* For scd1 reactivates: records that were previously deactivated and now reactivated will have their column **_record_deleted_at_ts_** nullified and their column **_record_updated_at_ts_** populated.

---

## BigQuery notes

These materializations target **BigQuery** (`dbt-bigquery`). Behaviour specific to the warehouse:

* **Surrogate key (`sk_col`)** — BigQuery has no sequences, so the key is a sequential `INT64` generated as
  `sk_offset + ROW_NUMBER() OVER ()`. The values increase monotonically across runs (with possible gaps), just
  like a sequence.
* **Surrogate-key watermark (no recycling)** — `sk_offset` is **not** taken from `MAX(sk)` of the dimension
  (which would recycle keys if rows were ever physically deleted or the table was rebuilt). Instead each run
  reads it from a small persistent metadata table, **`<dataset>.__scd_sk_watermark`** (`sk_name STRING, max_sk INT64`),
  taking `GREATEST(current MAX(sk), stored watermark)` and advancing the watermark afterwards. Because the watermark
  is never decremented, a previously issued key is **never reused** — even after a purge/retention job removes rows
  or after a `--full-refresh`. This restores the durability the original Snowflake `SEQUENCE` provided.
  * **Shared per dataset.** There is one `__scd_sk_watermark` table per dataset, holding **one row per `sk_col`**
    (keyed by `sk_name`). Every SCD model writing to that dataset shares the table but owns its own row, so models
    never interfere with each other's keys — provided each dimension uses a distinct `sk_col` name (which is the
    convention, e.g. `dim_contact_sk`). Models in different datasets get their own watermark table. **Do not drop it**
    unless you also intend to reset key numbering. Existing dimensions built before the watermark existed are picked
    up seamlessly (the first run seeds the watermark from their current `MAX(sk)`).
  * **Concurrency is safe.** Because the offset is `GREATEST(MAX(sk), watermark)`, a lost or stale watermark write
    self-heals from the dimension's own max. Running many SCD models in parallel (`threads > 1`) that share the
    watermark table can therefore only produce extra **gaps** in the key sequence — never a collision or a recycled
    key. (Running the *same* model against the *same* target twice simultaneously is still unsupported, as with any
    incremental model.)
* **Identifier case** — column names are normalised to **lowercase** to match BigQuery's case-sensitive,
  conventionally-lowercase identifiers. Use lowercase column names in your models and in `nk_col` / `change_cols` /
  `exclude_cols` / `sk_col`.
* **Timestamps** — ETL audit columns (`record_*_at_ts`) are `TIMESTAMP` (UTC). `record_updated_by` is populated with
  `SESSION_USER()`.
* **Helper tables** — each run builds two short-lived helper tables in the model's dataset (`<model>__temp` and
  `<model>__scd`). They are dropped automatically at the end of the run and also carry a 12-hour expiration as a
  safety net in case a run is interrupted. (The `__scd_sk_watermark` table is **not** transient — it must persist.)