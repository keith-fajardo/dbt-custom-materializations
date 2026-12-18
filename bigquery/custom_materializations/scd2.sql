{% materialization scd2, default %}
    {%- set config = model['config'] -%}

    {%- set target_table = model.get('alias', model.get('name')) -%}
    {%- set scd_staging_table = target_table ~ "__scd" -%}
    {%- set temp_table = target_table ~ "__temp" -%}

    {%- set nk_col = config.get('nk_col') %}
    {%- set nk_col = nk_col | map('lower') | list -%}
    {%- set sk_col = config.get('sk_col') | lower %}
    {%- set dk_col = config.get('dk_col') %}
    {%- set dk_enabled = config.get('dk_enabled') %}
    {%- set change_cols = config.get('change_cols') %}

    -- check if all columns are monitored for change; if no then convert all items in list to lowercase (BigQuery stores identifiers as written, conventionally lowercase)
    {% if change_cols | lower != "all" %}
        {%- set change_cols = change_cols | map('lower') | list -%}
    {% endif %}

    {%- set exclude_cols = config.get('exclude_cols') -%}
    {%- set exclude_cols = exclude_cols | map('lower') | list -%}

    -- Durable key for SCD Type 2
    {%- set dk_col = dk_col | lower -%}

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

    -- resolve the persistent surrogate-key offset (watermark) so keys are never recycled
    {% set sk_offset = get_or_init_sk_watermark(sk_col, target_relation, target_relation_exists) %}

    -- check if the target table already exists. If no, then create the initial table.
    {% if not target_relation_exists %}

        {% set build_sql = scd2_table_sql(model['compiled_code'], sk_col, dk_col, nk_col, sk_offset, dk_enabled) %}
        {% set final_sql = create_table_as(False, target_relation, build_sql) %}

    {% else %}
        -- code if table exists

        -- Build an empty table so that we can extract columns and compare what changed
        {{ build_temp_table(
                sql = model['compiled_code'],
                db_name = model.database,
                sch_name = model.schema,
                temp_table_name = temp_table,
                is_empty=True
        ) }}

        -- check if the temp table already exists. 
        {% set temp_relation_exists, temp_relation = get_or_create_relation(
                database=model.database,
                schema=model.schema,
                identifier=temp_table,
                type='table')
        -%}

        -- compare the staging and target and identify if there are new columns from source that are not in target
        {% set missing_columns = adapter.get_missing_columns(temp_relation, target_relation)
                                    | rejectattr('name', 'equalto', sk_col)
                                    | rejectattr('name', 'equalto', 'curr_rec_ind')
                                    | rejectattr('name', 'equalto', 'record_created_at_ts')
                                    | rejectattr('name', 'equalto', 'record_effective_at_ts')
                                    | rejectattr('name', 'equalto', 'record_expired_at_ts')
                                    | rejectattr('name', 'equalto', 'record_updated_at_ts')
                                    | rejectattr('name', 'equalto', 'record_updated_by')
                                    | list %}
        
        -- create the new columns in the target
        {% do create_columns(target_relation, missing_columns) %}

        -- get all columns of source table
        {% set source_columns = adapter.get_columns_in_relation(temp_relation) | map(attribute='column') | list %}

        -- create the scd2 staging table containing all inserts, updates, deletes
        {{ build_scd2_staging_table(
                sql = model['compiled_code'],
                target_relation = target_relation,
                staging_relation = scd_staging_table,
                nk_col = nk_col,
                dk_col = dk_col,
                change_cols = change_cols,
                exclude_cols = exclude_cols,
                source_columns = source_columns,
                new_columns = missing_columns | map(attribute='column') | list,
                db_name = model.database,
                sch_name = model.schema,
                sk_col = sk_col,
                sk_offset = sk_offset,
                dk_enabled = dk_enabled
        ) }}

        -- build the final sql merge query
        {% set final_sql = scd2_merge_sql(
                                sql = model['compiled_code'],
                                sk_col = sk_col,
                                nk_col = nk_col,
                                dk_col = dk_col,
                                source_columns = source_columns,
                                change_cols = change_cols,
                                exclude_cols = exclude_cols,
                                staging_table = scd_staging_table,
                                target_relation = target_relation,
                                new_columns = missing_columns | map(attribute='column') | list,
                                db_name = model.database,
                                sch_name = model.schema,
                                dk_enabled = dk_enabled
        ) %}

    {% endif %}

    -- run the merge query and insert/update/delete statements
    {% call statement('main') %}
        {{ final_sql }}
    {% endcall %}

    {% if not target_relation_exists %}
        {% call statement('scd2_insert_unknown_member') %}
            insert into {{ target_relation }} (
                {{ sk_col }},
                record_created_at_ts,
                record_effective_at_ts,
                record_updated_by,
                curr_rec_ind
            )
            values (
                -1,
                current_timestamp(),
                timestamp('1900-01-01'),
                session_user(),
                'Y'
            )
        {% endcall %}
    {% endif %}

    {% set should_revoke = should_revoke(target_relation_exists, full_refresh_mode=False) %}
    {% do apply_grants(target_relation, grant_config, should_revoke=should_revoke) %}

    {% do persist_docs(target_relation, model) %}

    {% if not target_relation_exists %}
        {% do create_indexes(target_relation) %}
    {% endif %}

    {{ run_hooks(post_hooks, inside_transaction=True) }}

    {{ adapter.commit() }}

    -- advance the persistent surrogate-key watermark so future runs never recycle a key
    {% do update_sk_watermark(sk_col, target_relation) %}

    -- clean up the helper tables (BigQuery has no session temp tables that auto-drop)
    {% if target_relation_exists %}
        {% do adapter.drop_relation(api.Relation.create(database=model.database, schema=model.schema, identifier=temp_table)) %}
        {% do adapter.drop_relation(api.Relation.create(database=model.database, schema=model.schema, identifier=scd_staging_table)) %}
    {% endif %}

    {{ run_hooks(post_hooks, inside_transaction=False) }}

    {{ return({'relations': [target_relation]}) }}

{% endmaterialization %}