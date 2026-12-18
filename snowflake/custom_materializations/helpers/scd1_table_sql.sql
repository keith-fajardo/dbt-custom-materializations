{% macro scd1_table_sql(sql, sk_col) %}

    select
        -- etl generated columns
        {{ surrogate_key(sk_col) }}::bigint as {{ sk_col }},
        current_timestamp::timestamp_tz as record_created_at_ts,
        null::timestamp_tz as record_updated_at_ts,
        null::timestamp_tz as record_deleted_at_ts,
        current_user()::varchar(100) as record_updated_by,
        *
    from (
        {{ sql }}
    ) sbq

{% endmacro %}