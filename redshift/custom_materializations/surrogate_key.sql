{% macro surrogate_key(cols) %}

    {# Numeric surrogate key: deterministic bigint derived from a list of
       column expressions. Stable across full refreshes and environment
       rebuilds. Uses 15 hex chars (60 bits) of the MD5 hash to stay within
       signed bigint range.

       Usage in a model:
         select {{ surrogate_key(['account_id', 'effective_date']) }} as dim_account_sk
         from ...

       Use src.col / tgt.col prefixes when the call site needs them. #}
    {%- set concat_expr -%}
        {%- for c in cols -%}
            coalesce({{ c }}::varchar, '')
            {{- " || '-' || " if not loop.last -}}
        {%- endfor -%}
    {%- endset -%}
    {{ return("strtol(substring(md5(" ~ concat_expr ~ "), 1, 15), 16)") }}

{% endmacro %}
