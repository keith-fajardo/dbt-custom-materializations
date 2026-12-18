{% macro build_temp_table(sql, db_name, sch_name, temp_table_name, is_empty=False) %}
    {% set query %}

        {{ log("Creating a temp table for SCD materialization: " ~ db_name ~ "." ~ sch_name ~ "." ~ temp_table_name, info=var('is_debugging_mode')) }}

        use database {{ db_name }};
        use schema {{ sch_name }};

        create or replace temp table {{ db_name }}.{{ sch_name }}.{{ temp_table_name }} as
        select * from ({{ sql }})
        {{ 'where false' if is_empty == True }};

    {% endset %}

    {{ log("Query for building temp table for SCD Materializations: " ~ query, info=var('is_debugging_mode')) }}

    {% set res_query = run_query(query) %}

    {% do return(temp_table_name) %}

{% endmacro %}