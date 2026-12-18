{% macro surrogate_key(sk_col_name) %}

        {% if target.name == 'prod'%}
            {% set db_name = 'PROD_COMMON' %}
        {% elif target.name == 'ci' %}
            {% set db_name = 'CI_COMMON' %}
        {% elif target.name == 'uat' %}
            {% set db_name = 'UAT_COMMON' %}
        {% else %}
            {{ log("⚠️ `target.name` did not match prod/ci/uat. Setting default database to DEV_COMMON.", info=True) }}
            {% set db_name = 'DEV_COMMON' %}
        {% endif %}

        {{ return(db_name ~ ".sequences.seq_" ~ sk_col_name  ~ ".nextval")  }}

{% endmacro %}