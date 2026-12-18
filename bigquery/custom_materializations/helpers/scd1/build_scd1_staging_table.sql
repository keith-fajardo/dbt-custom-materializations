{% macro build_scd1_staging_table(sql, target_relation, staging_relation, nk_col, change_cols, exclude_cols, source_columns, new_columns, db_name, sch_name, sk_col, sk_offset) %}

    {% set select = scd1_staging_table_sql(sql, target_relation, nk_col, change_cols, exclude_cols, source_columns, new_columns, sk_col, sk_offset) %} -- this contains sql to idenfity inserts, updates, deletes

    {{ log("Creating SQL for scd1 staging table: " ~ select, info=var('is_debugging_mode', false)) }}

    -- build a relation object so the fully-qualified name is backtick-quoted (BigQuery project ids often contain hyphens)
    {% set staging_rel = api.Relation.create(database=db_name, schema=sch_name, identifier=staging_relation) %}

    {% call statement('build_scd1_staging_relation') %}
        {{ create_table_as(True, staging_rel, select) }}
    {% endcall %}

{% endmacro %}
