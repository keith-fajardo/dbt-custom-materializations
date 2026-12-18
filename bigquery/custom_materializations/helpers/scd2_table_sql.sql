{% macro scd2_table_sql(sql, sk_col, dk_col, nk_col, sk_offset=0, dk_enabled=True) %}

    -- BigQuery has no sequences; the surrogate key is a sequential INT64 generated as
    -- sk_offset + row_number(). sk_offset is the persistent watermark (0 on a true
    -- first build, or the highest key ever issued when rebuilding an existing dimension).
    select
        -- etl generated columns
        {{ sk_offset }} + row_number() over () as {{ sk_col }},
        {% if dk_col != 'none' -%}{{ dbt_utils.generate_surrogate_key(nk_col) }} as {{ dk_col }},{% endif %}
        current_timestamp() as record_created_at_ts,
        current_timestamp() as record_effective_at_ts,
        cast(null as timestamp) as record_expired_at_ts,
        cast(null as timestamp) as record_updated_at_ts,
        session_user() as record_updated_by,
        'Y' as curr_rec_ind,
        *
    from (
        {{ sql }}
    ) sbq

{% endmacro %}
