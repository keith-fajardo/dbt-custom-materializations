{% macro scd2_table_sql(sql, sk_col, dk_col, nk_col, dk_enabled=True) %}

    select
        -- etl generated columns
        {{ surrogate_key(sk_col) }}::bigint as {{ sk_col }},
        {% if dk_col != 'NONE' -%}{{ dbt_utils.generate_surrogate_key(nk_col) }} as {{ dk_col }},{% endif %}
        current_timestamp::timestamp_tz as record_created_at_ts,
        current_timestamp::timestamp_tz as record_effective_at_ts,
        null::timestamp_tz as record_expired_at_ts,
        null::timestamp_tz as record_updated_at_ts,
        current_user()::varchar(100) as record_updated_by,
        'Y'::varchar(1) as curr_rec_ind,
        *
    from (
        {{ sql }}
    ) sbq

{% endmacro %}