{% macro scd2_table_sql(sql, sk_col, dk_col, nk_col, dk_enabled=True) %}

    select
        -- etl generated columns
        {{ surrogate_key(nk_col + ["current_timestamp::varchar"]) }} as {{ sk_col }},
        {% if dk_col != 'NONE' -%}{{ dbt_utils.generate_surrogate_key(nk_col) }} as {{ dk_col }},{% endif %}
        current_timestamp::timestamptz as record_created_at_ts,
        current_timestamp::timestamptz as record_effective_at_ts,
        null::timestamptz as record_expired_at_ts,
        null::timestamptz as record_updated_at_ts,
        current_user::varchar(100) as record_updated_by,
        'Y'::varchar(1) as curr_rec_ind,
        *
    from (
        {{ sql }}
    ) sbq

{% endmacro %}