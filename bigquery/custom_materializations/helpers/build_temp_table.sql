{% macro build_temp_table(sql, db_name, sch_name, temp_table_name, is_empty=False) %}

    -- BigQuery has no session-scoped temp tables that survive across dbt jobs, so this
    -- creates a real table (backtick-quoted via the relation) used only to inspect the
    -- model's columns. The expiration option is a safety net; the materialization also
    -- drops it explicitly at the end of the run.
    {% set temp_relation = api.Relation.create(database=db_name, schema=sch_name, identifier=temp_table_name) %}

    {% set query %}

        {{ log("Creating a helper table for SCD materialization: " ~ temp_relation, info=var('is_debugging_mode', false)) }}

        create or replace table {{ temp_relation }}
        options(expiration_timestamp = timestamp_add(current_timestamp(), interval 12 hour))
        as
        select * from ({{ sql }})
        {{ 'where false' if is_empty == True }};

    {% endset %}

    {{ log("Query for building helper table for SCD Materializations: " ~ query, info=var('is_debugging_mode', false)) }}

    {% set res_query = run_query(query) %}

    {% do return(temp_table_name) %}

{% endmacro %}
