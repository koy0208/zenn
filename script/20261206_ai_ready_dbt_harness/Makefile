# 記事の「具体的にどうやるか？」のケースA・ケースBを再現する。
# 2つのケースは同じSQLに同じコマンドを流す。違いはYAML（ハーネス）の有無だけ。
# PATH 上の dbt ではなく、script/pyproject.toml の dbt-duckdb を使う。
DBT ?= uv run dbt

.PHONY: case1 case2 clean

# 1：ハーネスなし（記事のケースA）
case1: export HARNESS_CASE = 1_no_harness
# 2：ハーネスあり（記事のケースB）
case2: export HARNESS_CASE = 2_with_harness

case1 case2:
	$(DBT) seed
	$(DBT) run
	$(DBT) show --select fct_orders
	$(DBT) test

clean:
	rm -rf target logs dev.duckdb
