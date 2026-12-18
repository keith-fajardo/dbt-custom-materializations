{% macro build_scd2_staging_table(sql, target_relation, staging_relation, nk_col, dk_col, change_cols, exclude_cols, source_columns, new_columns, db_name, sch_name, dk_enabled) %}

    {% set select = scd2_staging_table_sql(sql, target_relation, nk_col, dk_col, change_cols, exclude_cols, source_columns, new_columns, dk_enabled) %} -- this contains sql to idenfity inserts, updates, deletes

    {{ log("Creating SQL for scd2 staging table: " ~ select, info=var('is_debugging_mode')) }}

    {% call statement('build_scd2_staging_relation') %}
        {{ create_table_as(True, db_name ~ "." ~ sch_name ~ "." ~ staging_relation, select) }}
    {% endcall %}

{% endmacro %}