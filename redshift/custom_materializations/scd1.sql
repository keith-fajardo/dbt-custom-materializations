{% materialization scd1, default %}
    {%- set config = model['config'] -%}

    {%- set target_table = model.get('alias', model.get('name')) -%}
    {%- set scd_staging_table = target_table ~ "__scd" -%}
    {%- set temp_table = target_table ~ "__temp" -%}

    {%- set nk_col = config.get('nk_col') %}
    {%- set nk_col = nk_col | map('upper') | list -%}
    {%- set sk_col = config.get('sk_col') %}
    {%- set change_cols = config.get('change_cols') %}

    -- check if all columns are monitored for change; if no then convert all items in list to uppercase
    {% if change_cols | lower != "all"  %}
        {%- set change_cols = change_cols | map('upper') | list -%}
    {% endif %}

    {%- set exclude_cols = config.get('exclude_cols') -%}
    {%- set exclude_cols = exclude_cols | map('upper') | list -%}

    -- grab current tables grants config for comparision later on
    {%- set grant_config = config.get('grants') -%}

    -- check if the target table already exists.
    {% set target_relation_exists, target_relation = get_or_create_relation(
            database=model.database,
            schema=model.schema,
            identifier=target_table,
            type='table') -%}

    -- check if the target relation is a table
    {%- if not target_relation.is_table -%}
        {% do exceptions.relation_wrong_type(target_relation, 'table') %}
    {%- endif -%}

    {{ run_hooks(pre_hooks, inside_transaction=False) }}

    {{ run_hooks(pre_hooks, inside_transaction=True) }}

    -- check if the target table already exists. If no, or if full-refresh flag is set, create the initial table.
    {% if not target_relation_exists or flags.FULL_REFRESH %}

        {% if target_relation_exists %}
            {% do adapter.drop_relation(target_relation) %}
        {% endif %}

        {% set build_sql = scd1_table_sql(model['compiled_code'], sk_col, nk_col) %}

        {% call statement('main') %}
            {{ create_table_as(False, target_relation, build_sql) }}
        {% endcall %}

        -- insert the unknown-member sentinel row (sk = -1) so facts can join
        -- with coalesce(...sk, -1) instead of left joins. All other columns
        -- default to null.
        {% call statement('scd1_insert_unknown_member') %}
            insert into {{ target_relation }} (
                {{ sk_col }},
                record_created_at_ts,
                record_updated_by
            )
            values (
                -1,
                sysdate::timestamp,
                current_user::varchar(100)
            );
        {% endcall %}

    {% else %}
        -- code if table exists

        {{ log("temp relation: " ~ temp_table, info=var('is_debugging_mode')) }}

        -- Build an empty table so that we can extract columns and compare what changed
        {{ build_temp_table(
                sql = model['compiled_code'],
                db_name = model.database,
                sch_name = model.schema,
                temp_table_name = temp_table,
                is_empty=True
        ) }}

        -- construct the temp relation directly with lowercased identifiers so that
        -- get_columns_in_relation (which queries information_schema without lower()) matches correctly
        {% set temp_relation = api.Relation.create(
                database=model.database,
                schema=model.schema | lower,
                identifier=temp_table | lower,
                type='table')
        %}

        -- compare the staging and target and identify if there are new columns from source that are not in target
        {% set missing_columns = adapter.get_missing_columns(temp_relation, target_relation)
                                    | rejectattr('name', 'equalto', sk_col)
                                    | rejectattr('name', 'equalto', 'RECORD_CREATED_AT_TS')
                                    | rejectattr('name', 'equalto', 'RECORD_UPDATED_AT_TS')
                                    | rejectattr('name', 'equalto', 'RECORD_UPDATED_BY')
                                    | list %}

        -- create the new columns in the target
        {% do create_columns(target_relation, missing_columns) %}

        -- get all columns of source table
        {% set source_columns = adapter.get_columns_in_relation(temp_relation) | map(attribute='column') | list %}

        -- create the scd1 staging table containing all inserts, updates, deletes
        {{ build_scd1_staging_table(
                sql = model['compiled_code'],
                target_relation = target_relation,
                staging_relation = scd_staging_table,
                nk_col = nk_col,
                change_cols = change_cols,
                exclude_cols = exclude_cols,
                source_columns = source_columns,
                new_columns = missing_columns | map(attribute='column') | list,
                db_name=model.database,
                sch_name=model.schema
        ) }}

        -- run all dml operations (update, insert, deactivate, reactivate, backfill)
        -- scd1_merge_sql executes each operation as its own statement internally
        {{ scd1_merge_sql(
                sql = model['compiled_code'],
                sk_col = sk_col,
                nk_col = nk_col,
                source_columns = source_columns,
                change_cols = change_cols,
                exclude_cols = exclude_cols,
                staging_table = scd_staging_table,
                target_relation = target_relation,
                new_columns = missing_columns | map(attribute='column') | list,
                db_name=model.database,
                sch_name=model.schema
        ) }}

        -- clean up the staging table created during this run
        {% set staging_relation = adapter.get_relation(
                database=model.database,
                schema=model.schema,
                identifier=scd_staging_table
        ) %}
        {% if staging_relation %}
            {% do adapter.drop_relation(staging_relation) %}
        {% endif %}

        -- clean up the temp table created during this run
        {% do adapter.drop_relation(temp_relation) %}

    {% endif %}

    {% set should_revoke = should_revoke(target_relation_exists, full_refresh_mode=flags.FULL_REFRESH) %}
    {% do apply_grants(target_relation, grant_config, should_revoke=should_revoke) %}

    {% do persist_docs(target_relation, model) %}

    {% if not target_relation_exists or flags.FULL_REFRESH %}
        {% do create_indexes(target_relation) %}
    {% endif %}

    {{ run_hooks(post_hooks, inside_transaction=True) }}

    {{ adapter.commit() }}

    {{ run_hooks(post_hooks, inside_transaction=False) }}

    {{ return({'relations': [target_relation]}) }}

{% endmaterialization %}