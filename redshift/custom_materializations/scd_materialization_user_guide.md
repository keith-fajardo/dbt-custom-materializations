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