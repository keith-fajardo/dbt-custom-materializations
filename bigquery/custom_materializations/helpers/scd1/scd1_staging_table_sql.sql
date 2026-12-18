{% macro scd1_staging_table_sql(source_sql, target_relation, nk_col, change_cols, exclude_cols, source_columns, new_columns, sk_col, sk_offset) %}

    {% set tgt_chg_cols_with_prefix = [] %}
    {% set src_chg_cols_with_prefix = [] %}

    {% if change_cols | lower == "all" %}

        -- reset the change_cols
        {% set change_cols = [] %}

        -- exclude nk_cols from source_columns;also exclude the new columns in the update because we don't want to trigger a false update.
        {%- set change_cols = (change_cols + source_columns) | reject('in', nk_col) | reject('in', new_columns) | list -%}
        {% for col in change_cols %}
            {% do src_chg_cols_with_prefix.append("src." ~ col) %}
            {% do tgt_chg_cols_with_prefix.append("tgt." ~ col) %}
        {% endfor %}

    {% elif exclude_cols %}

        -- exclude_cols and nk_cols from source_columns; also exclude the new columns in the update because we don't want to trigger a false update.
        {%- set change_cols = source_columns | reject('in', exclude_cols) | reject('in', nk_col) | reject('in', new_columns) | list -%}
        {% for col in change_cols %}
            {% do src_chg_cols_with_prefix.append("src." ~ col) %}
            {% do tgt_chg_cols_with_prefix.append("tgt." ~ col) %}
        {% endfor %}

    {% else %}

        {% for col in change_cols %}
            {% do src_chg_cols_with_prefix.append("src." ~ col) %}
            {% do tgt_chg_cols_with_prefix.append("tgt." ~ col) %}
        {% endfor %}

    {% endif %}



    with

    source as (
        select * from ({{ source_sql }}) as subq
    ),

    target as (
        select * from {{ target_relation }}
    ),

    inserts as (
        select 
            'insert' as change_type,
            src.*
        from source as src
        left join target as tgt
            on
                {% for col in nk_col %}
                    tgt.{{ col }} = src.{{ col }}{{ ' and' if not loop.last }}
                {% endfor %}
        where
            {% for col in nk_col %}
                tgt.{{ col }} is null {{ 'or' if not loop.last }}
            {% endfor %}
    ),

    updates as (
        select
            'update' as change_type,
            src.*
        from source as src
        left join target as tgt
            on
                {% for col in nk_col %}
                    tgt.{{ col }} = src.{{ col }}{{ ' and' if not loop.last }}
                {% endfor %}
        where
            {{ dbt_utils.generate_surrogate_key(src_chg_cols_with_prefix) }} !=  {{ dbt_utils.generate_surrogate_key(tgt_chg_cols_with_prefix) }} 
    ),
    
    deletes as (
        select
            'delete' as change_type,
            {% for col in source_columns %}
                tgt.{{ col }}{{ ',' if not loop.last }}
            {% endfor %}
        from target as tgt
        left join source as src
            on
                {% for col in nk_col %}
                    tgt.{{ col }} = src.{{ col }}{{ ' and' if not loop.last }}
                {% endfor %}
        where
            {% for col in nk_col %}
                src.{{ col }} is null {{ 'or' if not loop.last }}
            {% endfor %}    
            and tgt.record_deleted_at_ts is null
    ),

    reactivates as (
        select
            'reactivate' as change_type,
            src.*
        from target as tgt
        inner join source as src
            on
                {% for col in nk_col %}
                    tgt.{{ col }} = src.{{ col }}{{ ' and' if not loop.last }}
                {% endfor %}
            where
                tgt.record_deleted_at_ts is not null
                and
                    {% for col in nk_col %}
                        src.{{ col }} is not null{{ ' and' if not loop.last }}
                    {% endfor %}
    ),

    unioned as (
        select * from inserts
        union all
        select * from updates
        union all
        select * from deletes
        union all
        select * from reactivates
    )

    -- Pre-compute the sequential INT64 surrogate key for every staging row.
    -- sk_offset is the persistent watermark (>= the highest key ever issued), so new
    -- keys never collide with existing ones and are never recycled after purges/rebuilds;
    -- row_number() makes them unique within this batch. BigQuery has no sequences, so the
    -- merge insert simply reads src.{{ sk_col }}.
    select
        {{ sk_offset }} + row_number() over () as {{ sk_col }},
        *
    from unioned

{% endmacro %}