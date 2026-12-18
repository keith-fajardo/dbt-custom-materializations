{% macro scd2_merge_sql(sql, sk_col, nk_col, dk_col, source_columns, change_cols, exclude_cols, staging_table, target_relation, new_columns, db_name, sch_name, dk_enabled=True) %}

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

    -- expire active target rows for which staging has an update or delete
    update {{ target_relation }}
    set
        curr_rec_ind = 'N',
        record_expired_at_ts = current_timestamp::timestamptz,
        record_updated_at_ts = current_timestamp::timestamptz,
        record_updated_by = current_user::varchar(100)
    where
        curr_rec_ind = 'Y'
        and exists (
            select 1
            from {{ db_name }}.{{ sch_name }}.{{ staging_table }} as src
            where
                {% for col in nk_col %}
                    {{ target_relation }}.{{ col }} = src.{{ col }} and
                {% endfor %}
                src.change_type in ('update', 'delete')
        );

    -- insert brand-new natural keys (no row of any kind in target yet)
    insert into {{ target_relation }} (
        {{ sk_col }},
        {% if dk_col != 'NONE' %}{{ dk_col }},{% endif %}
        record_created_at_ts,
        record_effective_at_ts,
        record_expired_at_ts,
        record_updated_at_ts,
        record_updated_by,
        curr_rec_ind,
        {{ insert_cols_csv }}
    )
    select
        {{ surrogate_key(nk_cols_prefixed + ["current_timestamp::varchar"]) }},
        {% if dk_col != 'NONE' %}src.{{ dk_col }},{% endif %}
        current_timestamp::timestamptz,
        current_timestamp::timestamptz,
        null::timestamptz,
        null::timestamptz,
        current_user::varchar(100),
        'Y'::varchar(1),
        {{ insert_cols_with_prefix_csv }}
    from {{ db_name }}.{{ sch_name }}.{{ staging_table }} as src
    where src.change_type = 'insert'
      and not exists (
        select 1
        from {{ target_relation }} as tgt
        where
            {% for col in nk_col %}
                tgt.{{ col }} = src.{{ col }}{{ ' and' if not loop.last }}
            {% endfor %}
      );

    -- insert new versions for upsert records (after expiring the old ones above)
    insert into {{ target_relation }}
    select
        {{ surrogate_key(nk_col + ["current_timestamp::varchar"]) }} as {{ sk_col }},
        {% if dk_col != 'NONE' %}{{ dk_col }},{% endif %}
        current_timestamp::timestamptz as record_created_at_ts,
        current_timestamp::timestamptz as record_effective_at_ts,
        null::timestamptz as record_expired_at_ts,
        null::timestamptz as record_updated_at_ts,
        current_user::varchar(100) as record_updated_by,
        'Y'::varchar(1) as curr_rec_ind,
        {{ insert_cols_csv }}
    from {{ db_name }}.{{ sch_name }}.{{ staging_table }}
    where change_type = 'update';

    -- reactivate records that were previously deactivated
    insert into {{ target_relation }}
    select
        {{ surrogate_key(nk_cols_prefixed + ["current_timestamp::varchar"]) }} as {{ sk_col }},
        {% if dk_col != 'NONE' %}{{ dk_col }},{% endif %}
        current_timestamp::timestamptz as record_created_at_ts,
        current_timestamp::timestamptz as record_effective_at_ts,
        null::timestamptz as record_expired_at_ts,
        null::timestamptz as record_updated_at_ts,
        current_user::varchar(100) as record_updated_by,
        'Y'::varchar(1) as curr_rec_ind,
        {{ insert_cols_csv }}
    from {{ db_name }}.{{ sch_name }}.{{ staging_table }} as src
    where exists (
        select 1
        from {{ target_relation }} as tgt
        where
            {% for col in nk_col %}
                tgt.{{ col }} = src.{{ col }}{{ ' and' if not loop.last }}
            {% endfor %}
            and tgt.curr_rec_ind = 'N'
            and src.change_type = 'insert'
    );

    -- if there are new columns, backfill target's columns with the value from the source
    {% if new_columns %}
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
    {% endif %}

{% endmacro %}