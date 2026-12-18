{% macro scd1_table_sql(sql, sk_col, nk_col) %}

    select
        -- etl generated columns
        {{ surrogate_key(nk_col) }} as {{ sk_col }},
        sysdate::timestamp as record_created_at_ts,
        null::timestamp as record_updated_at_ts,
        null::timestamp as record_deleted_at_ts,
        current_user::varchar(100) as record_updated_by,
        *
    from (
        {{ sql }}
    ) sbq

{% endmacro %}