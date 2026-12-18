# dbt-custom-materializations

Custom dbt materializations and macros for building and maintaining dimension tables on **Redshift**, **Snowflake**, and **BigQuery**. Includes SCD Type 1, SCD Type 2, a surrogate key macro, and an incremental materialization with automatic schema evolution.

---

## Contents

| Materialization / Macro | Redshift | Snowflake | BigQuery |
|---|:---:|:---:|:---:|
| `scd1` | ✓ | ✓ | ✓ |
| `scd2` | ✓ | ✓ | ✓ |
| `surrogate_key` macro | ✓ | ✓ | — |
| SK watermark (auto) | — | — | ✓ |
| `incremental_schema_evol` | — | ✓ | — |

---

## Installation

Copy the relevant folder (`redshift/`, `snowflake/`, or `bigquery/`) into your dbt project's `macros/` directory, preserving the subfolder structure so dbt can resolve the helper macros.

```
macros/
└── custom_materializations/
    ├── scd1.sql
    ├── scd2.sql
    ├── surrogate_key.sql
    └── helpers/
        ├── build_temp_table.sql
        ├── scd1_table_sql.sql
        ├── scd2_table_sql.sql
        ├── scd1/
        │   ├── build_scd1_staging_table.sql
        │   ├── scd1_merge_sql.sql
        │   └── scd1_staging_table_sql.sql
        └── scd2/
            ├── build_scd2_staging_table.sql
            ├── scd2_merge_sql.sql
            └── scd2_staging_table_sql.sql
```

---

## SCD Type 1 (`scd1`)

Maintains a **current-state** dimension table. On each run it detects inserts, updates, soft-deletes, and reactivations and applies them to the target table in place — no historical rows are kept.

### Columns added automatically

| Column | Description |
|---|---|
| `{sk_col}` | Surrogate key (bigint) |
| `record_created_at_ts` | Timestamp when the row was first inserted |
| `record_updated_at_ts` | Timestamp of the most recent update |
| `record_updated_by` | DB user that last wrote the row |
| `record_deleted_at_ts` | Populated when the row disappears from source; nullified on reactivation |

### Configuration

```sql
{{ config(
    materialized = "scd1",
    sk_col       = "<surrogate key column name>",
    nk_col       = ["<natural key column(s)>"],
    change_cols  = ["<columns to watch>"] or "all",   -- mutually exclusive with exclude_cols
    exclude_cols = ["<columns to ignore>"]             -- mutually exclusive with change_cols
) }}
```

| Parameter | Required | Description |
|---|:---:|---|
| `sk_col` | Yes | Name of the surrogate key column. Convention: `dim_<entity>_sk`. |
| `nk_col` | Yes | List of natural key column(s). Supports composite keys. |
| `change_cols` | One of | `"all"` to watch every non-NK column, or a list of specific column names. |
| `exclude_cols` | One of | Columns to skip when watching for changes (the rest are watched). |

### Sample configurations

**Watch all columns**
```sql
{{ config(
    materialized = "scd1",
    sk_col       = "dim_contact_sk",
    nk_col       = ["contact_id"],
    change_cols  = "all"
) }}
```

**Watch a subset of columns**
```sql
{{ config(
    materialized = "scd1",
    sk_col       = "dim_contact_sk",
    nk_col       = ["contact_id"],
    change_cols  = ["first_name", "last_name"]
) }}
```

**Exclude specific columns**
```sql
{{ config(
    materialized = "scd1",
    sk_col       = "dim_contact_sk",
    nk_col       = ["contact_id"],
    exclude_cols = ["last_name"]
) }}
```

**Composite natural key**
```sql
{{ config(
    materialized = "scd1",
    sk_col       = "dim_order_sk",
    nk_col       = ["order_id", "line_item_id"],
    change_cols  = "all"
) }}
```

### Behavior notes

- **Soft deletes** — rows that disappear from source are retained in the target with `record_deleted_at_ts` populated.
- **Reactivations** — if a previously deleted row reappears in source, `record_deleted_at_ts` is set back to `null` and `record_updated_at_ts` is refreshed.
- **Schema evolution** — new columns in the source are automatically added to the target and backfilled.
- **Unknown member row** *(Redshift only)* — on first load a sentinel row with `sk = -1` is inserted so fact tables can join with `coalesce(...sk, -1)` instead of left joins.
- **Full refresh** *(Redshift only)* — passing `--full-refresh` rebuilds the table from scratch and re-inserts the unknown member row.
- **BigQuery** — column names are treated as lowercase (BigQuery convention). Temp and staging tables are explicitly dropped at the end of each run since BigQuery has no session-scoped temporary tables.

---

## SCD Type 2 (`scd2`)

Maintains a **full-history** dimension table. When a tracked column changes, the current row is expired and a new row is inserted as the active version.

### Columns added automatically

| Column | Description |
|---|---|
| `{sk_col}` | Surrogate key (bigint); unique per row version |
| `{dk_col}` | Durable key (bigint); stable across versions for the same entity — only present when `dk_enabled = true` |
| `curr_rec_ind` | `'Y'` for the active version, `'N'` for expired versions |
| `record_created_at_ts` | Timestamp when this row version was inserted |
| `record_effective_at_ts` | When this version became active |
| `record_expired_at_ts` | When this version was superseded; `null` for active rows |
| `record_updated_at_ts` | Timestamp of the last metadata update to this row |
| `record_updated_by` | DB user that last wrote the row |

### Configuration

```sql
{{ config(
    materialized = "scd2",
    sk_col       = "<surrogate key column name>",
    nk_col       = ["<natural key column(s)>"],
    dk_col       = "<durable key column name>",  -- required when dk_enabled = true
    dk_enabled   = true | false,
    change_cols  = ["<columns to watch>"] or "all",
    exclude_cols = ["<columns to ignore>"]
) }}
```

| Parameter | Required | Description |
|---|:---:|---|
| `sk_col` | Yes | Surrogate key column name. Convention: `dim_<entity>_sk`. |
| `nk_col` | Yes | List of natural key column(s). |
| `dk_col` | Conditional | Durable key column name. Required when `dk_enabled = true`. |
| `dk_enabled` | No | Set to `true` to add a stable durable key that persists across row versions. |
| `change_cols` | One of | `"all"` or a list of specific column names to track. |
| `exclude_cols` | One of | Columns to exclude from change tracking. |

### Sample configurations

**Full history, no durable key**
```sql
{{ config(
    materialized = "scd2",
    sk_col       = "dim_account_sk",
    nk_col       = ["account_id"],
    change_cols  = "all"
) }}
```

**Full history with durable key**
```sql
{{ config(
    materialized = "scd2",
    sk_col       = "dim_account_sk",
    nk_col       = ["account_id"],
    dk_col       = "dim_account_dk",
    dk_enabled   = true,
    change_cols  = "all"
) }}
```

### Behavior notes

- **Updates** — the active row is expired (`curr_rec_ind = 'N'`, `record_expired_at_ts` set) and a new row is inserted as the current version.
- **Deletes** — the active row is expired; no new row is inserted.
- **Reactivations** — if a previously expired natural key reappears in source, a new active row is inserted.
- **Schema evolution** — new source columns are automatically added to the target and backfilled across all existing rows.
- **Unknown member row** *(Redshift only)* — on first load a sentinel row with `sk = -1` and `record_effective_at_ts = '1900-01-01'` is inserted.
- **BigQuery** — column names are treated as lowercase. Temp and staging tables are explicitly dropped after each run.

---

## `surrogate_key` macro

Generates a numeric surrogate key from one or more column expressions. The implementation differs by warehouse.

### Redshift

Produces a deterministic **bigint** by taking 15 hex characters (60 bits) of the MD5 of the concatenated column values. Stable across full refreshes and environment rebuilds.

```sql
select
    {{ surrogate_key(['account_id', 'effective_date']) }} as dim_account_sk
from {{ ref('stg_accounts') }}
```

### Snowflake

Reads the next value from a pre-created sequence, scoped to the target environment (`PROD_COMMON`, `CI_COMMON`, `UAT_COMMON`, or `DEV_COMMON`).

```sql
select
    {{ surrogate_key('dim_account_sk') }} as dim_account_sk
from {{ ref('stg_accounts') }}
```

Sequences must be created before the first model run. Use the `create_sequences` macro:

```bash
dbt run-operation create_sequences --args '{"sk_col_name": "dim_account_sk", "db_name": "DEV_COMMON"}'
```

### BigQuery — surrogate key watermark

BigQuery has no native sequences. The materializations use a persistent **watermark table** (`__scd_sk_watermark`, created automatically in the same dataset) to issue monotonically increasing integers that are safe across rebuilds and data purges.

On each run the offset is resolved as:
```
GREATEST(MAX(sk_col) in target, stored watermark)
```

After the run, the watermark is advanced to the new maximum — it is never decremented. This means a `--full-refresh` or a retention-based purge of old rows will never recycle a previously issued surrogate key and corrupt historical foreign keys in fact tables.

No setup is required; the watermark table is created automatically on the first run.

---

## `incremental_schema_evol` (Snowflake only)

An extension of dbt's built-in `incremental` materialization that **automatically detects new source columns** and triggers a full refresh when the schema changes, rather than silently ignoring them.

### Configuration

Uses all standard dbt incremental config options:

```sql
{{ config(
    materialized      = "incremental_schema_evol",
    unique_key        = "id",
    incremental_strategy = "merge"
) }}
```

### Behavior notes

- On a normal run with no schema changes, behaves identically to the standard incremental materialization.
- When new columns are detected in the source, the model automatically runs in full-refresh mode and logs an info message: `ℹ️ Column change detected between source and target. This model will run in full-refresh.`
- Supports all incremental strategies available in the Snowflake adapter (`merge`, `delete+insert`, etc.).

---

## Versioning

Releases are automated via [semantic-release](https://github.com/semantic-release/semantic-release) on every merge to `main`. The `CHANGELOG.md` is updated automatically based on conventional commit messages.

---

## Repository structure

```
.
├── redshift/
│   └── custom_materializations/
│       ├── scd1.sql
│       ├── scd2.sql
│       ├── surrogate_key.sql
│       └── helpers/
├── snowflake/
│   └── custom_materializations/
│       ├── scd1.sql
│       ├── scd2.sql
│       ├── surrogate_key.sql
│       ├── incremental_schema_evol.sql
│       └── helpers/
├── bigquery/
│   └── custom_materializations/
│       ├── scd1.sql
│       ├── scd2.sql
│       └── helpers/
│           ├── sk_watermark.sql    # persistent SK watermark (replaces sequences)
│           ├── build_temp_table.sql
│           ├── scd1_table_sql.sql
│           ├── scd2_table_sql.sql
│           ├── scd1/
│           └── scd2/
└── helpers/
    ├── create_sequences.sql        # Snowflake: create surrogate key sequences
    └── drop_schemas_in_db.sql
```
