{% macro scd1_merge_sql(sql, sk_col, nk_col, source_columns, change_cols, exclude_cols, staging_table, target_relation, new_columns, db_name, sch_name) %}

    {#
        Redshift does not support MERGE with conditions after WHEN MATCHED / WHEN NOT MATCHED.
        Each operation (update, insert, deactivate, reactivate) is run as a separate statement.
        Redshift also does not allow aliasing the target table in UPDATE ... FROM.
    #}

    {% set tgt_chg_cols_with_prefix = [] %}
    {% set src_chg_cols_with_prefix = [] %}
    {% set insert_cols = [] %}
    {% set insert_cols_with_prefix = [] %}
    {% set nk_cols_prefixed = [] %}

    {% for col in nk_col %}
        {%- do nk_cols_prefixed.append("src." ~ col) -%}
    {% endfor %}

    {% for col in source_columns %}
        {%- do insert_cols.append(col) -%}
        {%- do insert_cols_with_prefix.append("src." ~ col) -%}
    {% endfor %}

    {%- set insert_cols_csv = insert_cols | join(', ') -%}
    {%- set insert_cols_with_prefix_csv = insert_cols_with_prefix | join(', ') -%}

    {% if change_cols | lower == "all" %}

        {% set change_cols = [] %}
        {%- set change_cols = (change_cols + source_columns) | reject('in', nk_col) | reject('in', new_columns) | list -%}
        {% for col in change_cols %}
            {% do src_chg_cols_with_prefix.append("src." ~ col) %}
            {% do tgt_chg_cols_with_prefix.append("tgt." ~ col) %}
        {% endfor %}

    {% elif exclude_cols %}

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

    -- 1. update changed records
    {% call statement('main') %}
        update {{ target_relation }}
        set
            {% for col in change_cols %}
                {{ col }} = src.{{ col }},
            {% endfor %}
            record_updated_at_ts = sysdate::timestamp,
            record_updated_by = current_user::varchar(100)
        from {{ db_name }}.{{ sch_name }}.{{ staging_table }} as src
        where
            {% for col in nk_col %}
                {{ target_relation }}.{{ col }} = src.{{ col }}{{ ' and' if not loop.last }}
            {% endfor %}
            and src.change_type = 'update'
    {% endcall %}

    -- 2. insert new records
    {% call statement('scd1_insert') %}
        insert into {{ target_relation }} (
            {{ sk_col }},
            record_created_at_ts,
            record_updated_by,
            {{ insert_cols_csv }}
        )
        select
            {{ surrogate_key(nk_cols_prefixed) }},
            sysdate::timestamp,
            current_user::varchar(100),
            {{ insert_cols_with_prefix_csv }}
        from {{ db_name }}.{{ sch_name }}.{{ staging_table }} as src
        where src.change_type = 'insert'
    {% endcall %}

    -- 3. deactivate deleted records
    {% call statement('scd1_deactivate') %}
        update {{ target_relation }}
        set
            record_deleted_at_ts = sysdate::timestamp
        from {{ db_name }}.{{ sch_name }}.{{ staging_table }} as src
        where
            {% for col in nk_col %}
                {{ target_relation }}.{{ col }} = src.{{ col }}{{ ' and' if not loop.last }}
            {% endfor %}
            and src.change_type = 'delete'
            and {{ target_relation }}.record_deleted_at_ts is null
    {% endcall %}

    -- 4. reactivate returning records
    {% call statement('scd1_reactivate') %}
        update {{ target_relation }}
        set
            record_deleted_at_ts = null,
            record_updated_at_ts = sysdate::timestamp
        from {{ db_name }}.{{ sch_name }}.{{ staging_table }} as src
        where
            {% for col in nk_col %}
                {{ target_relation }}.{{ col }} = src.{{ col }}{{ ' and' if not loop.last }}
            {% endfor %}
            and src.change_type = 'reactivate'
            and {{ target_relation }}.record_deleted_at_ts is not null
    {% endcall %}

    -- 5. backfill newly added columns
    {% if new_columns %}
        {% call statement('scd1_backfill_new_cols') %}
            update {{ target_relation }}
            set
                {% for col in new_columns %}
                    {{ col }} = src.{{ col }}{{ ',' if not loop.last }}
                {% endfor %}
            from ({{ sql }}) as src
            where
                {% for col in nk_col %}
                    {{ target_relation }}.{{ col }} = src.{{ col }}{{ ' and' if not loop.last }}
                {% endfor %}
        {% endcall %}
    {% endif %}

{% endmacro %}