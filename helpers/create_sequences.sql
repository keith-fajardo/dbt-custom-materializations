{% macro create_sequences(sk_col_name, db_name="DEV_COMMON") %}

{% if execute %}

        {% set qry_create_seq_surrogate_key %}

            -- Create sequence for generating surrogate key value
            create sequence if not exists {{ db_name }}.sequences.seq_{{ sk_col_name }}
            start with 1
            increment by 1
            order;

        {% endset %}

        {% set res_query = run_query(qry_create_seq_surrogate_key) %}
        {{ log("Created sequence: " ~ db_name ~ ".sequences.seq_" ~ sk_col_name, info=True) }}

{% endif %}

{% endmacro %}