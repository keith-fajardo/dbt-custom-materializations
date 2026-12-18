{% macro build_scd1_staging_table(sql, target_relation, staging_relation, nk_col, change_cols, exclude_cols, source_columns, new_columns, db_name, sch_name) %}

    {% set select = scd1_staging_table_sql(sql, target_relation, nk_col, change_cols, exclude_cols, source_columns, new_columns) %} -- this contains sql to idenfity inserts, updates, deletes

    {{ log("Creating SQL for scd1 staging table: " ~ select, info=var('is_debugging_mode')) }}

    {% call statement('build_scd1_staging_relation') %}
        {{ create_table_as(True, db_name ~ "." ~ sch_name ~ "." ~ staging_relation, select) }}
    {% endcall %}

{% endmacro %}