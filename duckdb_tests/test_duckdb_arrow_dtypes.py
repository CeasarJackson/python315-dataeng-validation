"""Small Arrow/DuckDB/Polars dtype regression cases.

Author: Dr. Ceasar Jackson Jr.
Purpose:
    Preserve values, nulls and supported types across local interoperability
    boundaries; document categorical metadata loss and explicit restoration.
Validation:
    .venv3152/bin/python -m pytest duckdb_tests/test_duckdb_arrow_dtypes.py -q
"""

from datetime import date, datetime
from decimal import Decimal

import pytest

pd = pytest.importorskip("pandas")
pa = pytest.importorskip("pyarrow")
duckdb = pytest.importorskip("duckdb")
pl = pytest.importorskip("polars")


def _roundtrip(series):
    source = pa.Table.from_pandas(pd.DataFrame({"value": series}), preserve_index=False)
    with duckdb.connect(":memory:") as connection:
        connection.register("probe", source)
        result = connection.sql("SELECT * FROM probe").to_arrow_table()
    final = pl.from_arrow(result).to_arrow()
    return source, result, final


@pytest.mark.parametrize(
    "values, arrow_type",
    [
        pytest.param(
            [Decimal("12.30"), None, Decimal("-0.01")],
            pa.decimal128(4, 2),
            id="decimal",
        ),
        pytest.param([b"abc", None, b""], pa.binary(), id="binary"),
        pytest.param([[1, None], None, []], pa.list_(pa.int64()), id="list"),
        pytest.param(
            [{"a": 1}, {"a": None}, None],
            pa.struct([("a", pa.int64())]),
            id="struct",
        ),
        pytest.param(
            [date(2026, 10, 31), None, date(2026, 11, 1)],
            pa.date32(),
            id="date",
        ),
        pytest.param(
            [datetime(2026, 10, 31, 12), None, datetime(2026, 11, 1, 12)],
            pa.timestamp("us"),
            id="naive-timestamp",
        ),
    ],
)
def test_arrow_dtype_values_and_nulls(values, arrow_type):
    """Keep explicit expected values, null placement and semantic type."""
    series = pd.Series(
        values, dtype="datetime64[us]" if pa.types.is_timestamp(arrow_type) else object
    )
    source, result, final = _roundtrip(series)
    expected = [{"value": value} for value in values]
    for table in (source, result, final):
        assert table.to_pylist() == expected
        assert table.column("value").null_count == 1
        actual_type = table.schema.field("value").type
        if pa.types.is_binary(arrow_type):
            # Polars may use large offsets when exporting variable-size values.
            assert pa.types.is_binary(actual_type) or pa.types.is_large_binary(
                actual_type
            )
        elif pa.types.is_list(arrow_type):
            assert pa.types.is_list(actual_type) or pa.types.is_large_list(actual_type)
            assert actual_type.value_type == arrow_type.value_type
        else:
            assert actual_type == arrow_type


def test_categorical_metadata_loss_and_explicit_restoration():
    """Preserve values while documenting lost categories and their order."""
    dtype = pd.CategoricalDtype(categories=["beta", "unused", "alpha"], ordered=True)
    series = pd.Series(["alpha", None, "beta"], dtype=dtype)
    source, result, final = _roundtrip(series)
    assert pa.types.is_dictionary(source.schema.field("value").type)
    assert source.schema.field("value").type.ordered
    expected = [{"value": "alpha"}, {"value": None}, {"value": "beta"}]
    for table in (result, final):
        assert table.to_pylist() == expected
        actual_type = table.schema.field("value").type
        assert pa.types.is_string(actual_type) or pa.types.is_large_string(actual_type)
    restored = result.to_pandas()["value"].astype(dtype)
    pd.testing.assert_series_equal(restored, series.rename("value"))
    assert list(restored.cat.categories) == ["beta", "unused", "alpha"]
    assert restored.cat.ordered
