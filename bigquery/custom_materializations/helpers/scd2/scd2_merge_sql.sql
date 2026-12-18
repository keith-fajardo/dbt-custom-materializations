{% macro scd2_merge_sql(sql, sk_col, nk_col, dk_col, source_columns, change_cols, exclude_cols, staging_table, target_relation, new_columns, db_name, sch_name, dk_enabled=True) %}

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

    -- build a relation object so the fully-qualified name is backtick-quoted (BigQuery project ids often contain hyphens)
    {% set staging_rel = api.Relation.create(database=db_name, schema=sch_name, identifier=staging_table) %}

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
    using {{ staging_rel }} as src
        on
            {% for col in nk_col %}
                tgt.{{ col }} = src.{{ col }}{{ ' and' if not loop.last }}
            {% endfor %}

    -- BigQuery requires unqualified column names on the left side of the merge update SET clause
    when matched and tgt.curr_rec_ind = 'Y' and src.change_type in ('update', 'delete')
            then update set
                curr_rec_ind = 'N',
                record_expired_at_ts = current_timestamp(),
                record_updated_at_ts = current_timestamp(),
                record_updated_by = session_user()

    when not matched and src.change_type in ('insert')
        then insert (
            {{ sk_col }},
            {% if dk_col != 'none' %}{{ dk_col }},{% endif %}
            record_created_at_ts,
            record_effective_at_ts,
            record_expired_at_ts,
            record_updated_at_ts,
            record_updated_by,
            curr_rec_ind,
            {{ insert_cols_csv }}
        )
        values (
            src.{{ sk_col }},
            {% if dk_col != 'none' %}src.{{ dk_col }},{% endif %}
            current_timestamp(),
            current_timestamp(),
            cast(null as timestamp),
            cast(null as timestamp),
            session_user(),
            'Y',
            {{ insert_cols_with_prefix_csv }}
        );

    -- insert new versions for upsert records (after expiring the old ones above)
    insert into {{ target_relation }}
    select
        {{ sk_col }} as {{ sk_col }},
        {% if dk_col != 'none' %}{{ dk_col }},{% endif %}
        current_timestamp() as record_created_at_ts,
        current_timestamp() as record_effective_at_ts,
        cast(null as timestamp) as record_expired_at_ts,
        cast(null as timestamp) as record_updated_at_ts,
        session_user() as record_updated_by,
        'Y' as curr_rec_ind,
        {{ insert_cols_csv }}
    from {{ staging_rel }}
    where change_type = 'update';

    -- reactivate records that were previously deactivated
    insert into {{ target_relation }}
    select
        {{ sk_col }} as {{ sk_col }},
        {% if dk_col != 'none' %}{{ dk_col }},{% endif %}
        current_timestamp() as record_created_at_ts,
        current_timestamp() as record_effective_at_ts,
        cast(null as timestamp) as record_expired_at_ts,
        cast(null as timestamp) as record_updated_at_ts,
        session_user() as record_updated_by,
        'Y' as curr_rec_ind,
        {{ insert_cols_csv }}
    from {{ staging_rel }} as src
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
        update {{ target_relation }} as tgt
        set
            {% for col in new_columns %}
                {{ col }} = src.{{ col }}{{ ' ,' if not loop.last }}
            {% endfor %}
        from ({{ sql }}) as src
        where
            {% for col in nk_col %}
                tgt.{{ col }} = src.{{ col }}{{ ' and' if not loop.last }}
            {% endfor %};
    {% endif %}

{% endmacro %}
