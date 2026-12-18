{% macro drop_schemas_in_db() %}

    {% set is_skipped = False %}

    {{ log("🏃 RUNNING ... Starting CI schema cleanup 🧹🧹🧹.", info=True) }}

    {% set db_list = var('ci_db_list') %}

    -- Check if the list is empty
    {% if db_list | length == 0 %}
        {{ log("ℹ️  INFO ...... You did not provide a list of databases. Nothing to do here. Bye! 👋", info=True) }}
        {% do return(True) %} -- This will short-circuit the macro and will stop if it detects no DB is in the list.
    {% endif %}

    -- Loop through all the DBs
    {% for db_name in db_list %}
        
        -- Check if the database is a PROD DB
        {% if db_name.upper().startswith('PROD') or db_name.upper().startswith('TEST') %}

            {{ log("⚠️  WARN ...... You are trying to drop schemas in " ~ db_name ~ ". Dropping schemas in production is not allowed. Please remove this DB from the list and re-run.", info=True) }}
            {{ log("ℹ️  INFO ...... Stopped CI schema cleanup. Nothing to do here. Bye! 👋", info=True) }}
            {% do return(True) %} -- This will short-circuit the loop and will stop if it detects any of the DB in the list is a prod db.

        -- Check if it's a CI DB
        {% elif db_name.upper().startswith('CI') %}

            -- Create the list of schemas to drop.
            {% set query %}

                use database {{ db_name }};

                select
                    concat('drop schema if exists ', catalog_name, '.', schema_name, ' cascade;', '~', catalog_name, '~', schema_name ) as drop_statements
                from {{ db_name }}.information_schema.schemata
                where catalog_name = '{{ db_name }}'
                and schema_name not in ('INFORMATION_SCHEMA', 'PUBLIC');

            {% endset %}

            -- Fetch the list of schemas
            {% set results = run_query(query) %}

            {% if results.rows | length == 0 %}

                {{ log("ℹ️  INFO ...... There are no schemas to drop in this DB. Skipping this DB.", info=True) }}
            
            {% else %}

                -- Loop through each drop statement in the list
                {% for row in results %}

                    {% set drop_statement = row[0].split('~')[0] %}
                    {% set ci_db_name = row[0].split('~')[1] %}
                    {% set ci_sch_name = row[0].split('~')[2] %}

                    {{ log("🏃 RUNNING ... Executing drop command: `" ~ drop_statement ~"`", info=True) }}

                    -- This will actually run the drop statement
                    {% set drop_result = run_query(drop_statement) %}

                    -- Check if the schema still exists
                    {% set is_schema_still_exist = is_schema_exist(db_name=ci_db_name, sch_name=ci_sch_name) -%}

                    {% if is_schema_still_exist != 'True' %}

                        {{ log("✅ SUCCESS ... Schema: " ~ ci_sch_name ~ " is now dropped!", info=True) }}

                    {% else %}

                        {{ log("❌ FAILED .... Failed to drop the schema: " ~ ci_sch_name ~ ". Please check if there is proper permission to drop this schema.", info=True) }}
                    
                    {% endif %}

                {% endfor %}

            {% endif %}

        {% else %}

            -- If the DB name is not within the specified format i.e. CI_ | PROD_ | TEST_
            {{ log("ℹ️  INFO ...... This DB: " ~ db_name ~ " is not valid based on the accepted DB names. Skipping this DB.", info=True) }}

            {% set is_skipped = True %}

        {% endif %}

        {% if is_skipped == False %}
            {{ log("✅ SUCCESS ... Schemas in database: " ~ db_name ~ " are now dropped 🎉.", info=True) }}
        {% endif %}

    {% endfor %}

    {{ log("✅ DONE ... CI schema cleanup is completed.", info=True) }}


{% endmacro %}