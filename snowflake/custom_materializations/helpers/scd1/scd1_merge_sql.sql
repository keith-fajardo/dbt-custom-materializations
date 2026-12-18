{% macro scd1_merge_sql(sql, sk_col, nk_col, source_columns, change_cols, exclude_cols, staging_table, target_relation, new_columns, db_name, sch_name) %}

    {% set tgt_chg_cols_with_prefix = [] %}
    {% set src_chg_cols_with_prefix = [] %}
    {% set insert_cols = [] %}
    {% set insert_cols_with_prefix = [] %}

    {% for col in source_columns %}
        {%- do insert_cols.append(col) -%}
        {%- do insert_cols_with_prefix.append("src." ~ col) -%}
    {% endfor %}

    {%- set insert_cols_csv = insert_cols | join(', ') -%}
    {%- set insert_cols_with_prefix_csv = insert_cols_with_prefix | join(', ') -%}

    {% if change_cols | lower == "all" %}

        -- reset the change_cols
        {% set change_cols = [] %}

        -- exclude nk_cols from source_columns; also exclude the new columns in the update because we don't want to trigger a false update.
        {%- set change_cols = (change_cols + source_columns) | reject('in', nk_col) | reject('in', new_columns) | list -%}
        {% for col in change_cols %}
            {% do src_chg_cols_with_prefix.append("src." ~ col) %}
            {% do tgt_chg_cols_with_prefix.append("tgt." ~ col) %}
        {% endfor %}

    {% elif exclude_cols %}

        -- exclude exclude_cols and nk_cols from source_columns; also exclude the new columns in the update because we don't want to trigger a false update.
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

    merge into {{ target_relation }} as tgt
    using {{ db_name }}.{{ sch_name }}.{{ staging_table }} as src
        on
            {% for col in nk_col %}
                tgt.{{ col }} = src.{{ col }}{{ ' and' if not loop.last }}
            {% endfor %}

    when matched
        and src.change_type in ('update')
            then update set
                {% for col in change_cols %}
                    tgt.{{ col }} = src.{{ col }},
                {% endfor %}
                tgt.record_updated_at_ts = current_timestamp()::timestamp_tz,
                tgt.record_updated_by = current_user()

    when not matched
        and src.change_type = 'insert'
        then insert (
            {{ sk_col }},
            record_created_at_ts,
            record_updated_by,
            {{ insert_cols_csv }}
        )
        values (
            {{ surrogate_key(sk_col) }},
            current_timestamp()::timestamp_tz,
            current_user()::varchar(100),
            {{ insert_cols_with_prefix_csv }}
        );

        -- deactivate records
        update {{ target_relation }} as tgt
        set
            record_deleted_at_ts = current_timestamp::timestamp_tz
        where exists (
            select 1
            from {{ db_name }}.{{ sch_name }}.{{ staging_table }} as src
            where
                {% for col in nk_col %}
                    tgt.{{ col }} = src.{{ col }}{{ ' and' if not loop.last }}
                {% endfor %}
                and src.change_type = 'delete'
                and tgt.record_deleted_at_ts is null
        );

        -- reactivate records
        update {{ target_relation }} as tgt
        set
            record_deleted_at_ts = null,
            record_updated_at_ts = current_timestamp::timestamp_tz
        where exists (
            select 1
            from {{ db_name }}.{{ sch_name }}.{{ staging_table }} as src
            where
                {% for col in nk_col %}
                    tgt.{{ col }} = src.{{ col }}{{ ' and' if not loop.last }}
                {% endfor %}
                and src.change_type = 'reactivate'
                and tgt.record_deleted_at_ts is not null
        );



    -- if there are new columns, backfill target's columns with the value from the source
    {% if new_columns %}
        update {{ target_relation }} as tgt
        set
            {% for col in new_columns %}
                tgt.{{ col }} = src.{{ col }}{{ ',' if not loop.last }}
            {% endfor %}
        from ({{ sql }}) as src
        where
            {% for col in nk_col %}
                tgt.{{ col }} = src.{{ col }}{{ ' and' if not loop.last }}
            {% endfor %}
    {% endif %}

{% endmacro %}