{#
    Persistent surrogate-key watermark for BigQuery.

    BigQuery has no sequences. Deriving the next key purely from MAX(sk) in the
    target is unsafe if rows are ever physically removed (purge/retention jobs)
    or the table is rebuilt (--full-refresh) -- the max would drop and previously
    issued keys would be recycled, corrupting historical foreign keys.

    To behave like a real sequence, we keep a small metadata table that records the
    highest key ever issued per sk_col. The offset for new keys is taken from
    GREATEST(current target max, stored watermark), and the watermark is advanced
    (never decremented) after each run. Because the watermark is independent of the
    target's contents, purges and rebuilds can no longer recycle a key.
#}

{% macro scd_sk_watermark_relation(target_relation) %}
    {% do return(api.Relation.create(
        database=target_relation.database,
        schema=target_relation.schema,
        identifier='__scd_sk_watermark'
    )) %}
{% endmacro %}


{#
    Ensures the watermark table exists and returns the integer offset to use as the
    base for this run's surrogate keys: GREATEST(max key in target, stored watermark).
    On a brand-new dimension with no watermark row and no table, this returns 0.
#}
{% macro get_or_init_sk_watermark(sk_col, target_relation, target_relation_exists) %}

    {% set wm = scd_sk_watermark_relation(target_relation) %}

    {% set create_wm %}
        create table if not exists {{ wm }} (
            sk_name string,
            max_sk int64
        );
    {% endset %}
    {% do run_query(create_wm) %}

    -- only reference the target table in the max() when it actually exists (initial build has no target yet)
    {% set target_max_expr = "(select coalesce(max(" ~ sk_col ~ "), 0) from " ~ target_relation ~ ")" if target_relation_exists else "0" %}

    {% set offset_query %}
        select greatest(
            {{ target_max_expr }},
            coalesce((select max_sk from {{ wm }} where sk_name = '{{ sk_col }}'), 0)
        ) as sk_offset
    {% endset %}

    {% set results = run_query(offset_query) %}

    {% if execute %}
        {% set sk_offset = results.columns[0].values()[0] | int %}
    {% else %}
        {% set sk_offset = 0 %}
    {% endif %}

    {{ log("SCD surrogate-key offset for " ~ sk_col ~ ": " ~ sk_offset, info=var('is_debugging_mode', false)) }}

    {% do return(sk_offset) %}

{% endmacro %}


{#
    Advances the stored watermark to the highest key now present in the target
    (never decreasing it), so the next run continues above every key ever issued.
#}
{% macro update_sk_watermark(sk_col, target_relation) %}

    {% set wm = scd_sk_watermark_relation(target_relation) %}

    {% set update_query %}
        merge into {{ wm }} as w
        using (
            select
                '{{ sk_col }}' as sk_name,
                greatest(
                    coalesce((select max({{ sk_col }}) from {{ target_relation }}), 0),
                    coalesce((select max_sk from {{ wm }} where sk_name = '{{ sk_col }}'), 0)
                ) as max_sk
        ) as s
        on w.sk_name = s.sk_name
        when matched then update set max_sk = s.max_sk
        when not matched then insert (sk_name, max_sk) values (s.sk_name, s.max_sk);
    {% endset %}

    {% do run_query(update_query) %}

{% endmacro %}
