{% macro scd1_table_sql(sql, sk_col, sk_offset=0) %}

    -- BigQuery has no sequences; the surrogate key is a sequential INT64 generated as
    -- sk_offset + row_number(). sk_offset is the persistent watermark (0 on a true
    -- first build, or the highest key ever issued when rebuilding an existing dimension).
    select
        -- etl generated columns
        {{ sk_offset }} + row_number() over () as {{ sk_col }},
        current_timestamp() as record_created_at_ts,
        cast(null as timestamp) as record_updated_at_ts,
        cast(null as timestamp) as record_deleted_at_ts,
        session_user() as record_updated_by,
        *
    from (
        {{ sql }}
    ) sbq

{% endmacro %}
