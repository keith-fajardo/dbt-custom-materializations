{% macro build_temp_table(sql, db_name, sch_name, temp_table_name, is_empty=False) %}

    {{ log("Creating temp table for SCD materialization: " ~ db_name ~ "." ~ sch_name ~ "." ~ temp_table_name, info=var('is_debugging_mode')) }}

    {# Redshift: drop the table first (no CREATE OR REPLACE support), then recreate. #}
    {% set drop_sql %}
        drop table if exists {{ db_name }}.{{ sch_name }}.{{ temp_table_name }};
    {% endset %}
    {% do run_query(drop_sql) %}

    {% set create_sql %}
        create table {{ db_name }}.{{ sch_name }}.{{ temp_table_name }} as
        select * from ({{ sql }}) subq
        {{ 'where 1=0' if is_empty == True }};
    {% endset %}

    {{ log("Query for building temp table for SCD Materializations: " ~ create_sql, info=var('is_debugging_mode')) }}

    {% do run_query(create_sql) %}

    {% do return(temp_table_name) %}

{% endmacro %}