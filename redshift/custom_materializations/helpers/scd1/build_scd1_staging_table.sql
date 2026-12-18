{% macro build_scd1_staging_table(sql, target_relation, staging_relation, nk_col, change_cols, exclude_cols, source_columns, new_columns, db_name, sch_name) %}

    {% set select = scd1_staging_table_sql(sql, target_relation, nk_col, change_cols, exclude_cols, source_columns, new_columns) %} -- this contains sql to idenfity inserts, updates, deletes

    {{ log("Creating SQL for scd1 staging table: " ~ select, info=var('is_debugging_mode')) }}

    {% set staging_rel = api.Relation.create(
        database=db_name,
        schema=sch_name | lower,
        identifier=staging_relation | lower
    ) %}

    {%- set existing_staging_rel = adapter.get_relation(
        database=db_name,
        schema=sch_name | lower,
        identifier=staging_relation | lower
    ) -%}
    {% if existing_staging_rel %}
        {% do adapter.drop_relation(existing_staging_rel) %}
    {% endif %}

    {% call statement('build_scd1_staging_relation') %}
        {{ create_table_as(False, staging_rel, select) }}
    {% endcall %}

{% endmacro %}