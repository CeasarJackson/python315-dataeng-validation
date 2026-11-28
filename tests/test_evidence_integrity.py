#!/usr/bin/env python3
"""
===============================================================================
Project : Python 3.15 Data Engineering Validation Suite
Author  : Dr. Ceasar Jackson Jr.
File    : tests/test_evidence_integrity.py

Purpose
-------
Keep stored evidence transcripts honest. Every file under docs/evidence/ must
have its SHA-256 recorded in at least one Markdown document under docs/, so an
edited or substituted transcript is caught instead of silently trusted.

Compatibility Markers:
    Author: Dr. Ceasar Jackson Jr.
    Purpose: Verify each docs/evidence transcript's SHA-256 is recorded in a
        docs Markdown file.
    Validation: python -m pytest tests/test_evidence_integrity.py -v
===============================================================================
"""

from __future__ import annotations

import hashlib
from pathlib import Path

import pytest

PROJECT_ROOT = Path(__file__).resolve().parent.parent
DOCS = PROJECT_ROOT / "docs"
EVIDENCE_FILES = sorted(
    path for path in (DOCS / "evidence").glob("*") if path.is_file()
)
# Backup copies made by editing tools are not evidence.
EVIDENCE_FILES = [p for p in EVIDENCE_FILES if ".backup." not in p.name]


def _recorded_digests() -> str:
    """Concatenate every docs Markdown file, excluding backups."""
    return "\n".join(
        path.read_text(encoding="utf-8", errors="ignore")
        for path in DOCS.glob("*.md")
        if ".backup." not in path.name
    )


def test_evidence_files_discovered() -> None:
    assert EVIDENCE_FILES, "docs/evidence/ holds no transcripts"


@pytest.mark.parametrize("path", EVIDENCE_FILES, ids=lambda p: p.name)
def test_evidence_digest_is_recorded(path: Path) -> None:
    digest = hashlib.sha256(path.read_bytes()).hexdigest()
    assert digest in _recorded_digests(), (
        f"{path.name}: SHA-256 {digest} is not recorded in any docs/*.md file. "
        "Either the transcript changed or its digest was never documented."
    )
