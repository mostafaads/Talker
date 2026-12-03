"""Assemble explicitly approved OCR segments into one review-only receipt draft."""
from dataclasses import dataclass
from decimal import Decimal
from itertools import combinations
import json
import re
import sys

from .receipt_line_items import (
    INCLUDED_TAX, MAX_LINES, MAX_TEXT_BYTES, METADATA, SUMMARY, SUMMARY_LABELS,
    join_wrapped_lines, match_item, normalize_line, reconcile, review_item, summarize_amounts,
)
from .receipts import NUMBER, check_id, distinct, minor, priced, safe_label
from .usb_archive import unique_keys


MAX_SEGMENTS = 12
MAX_CANDIDATES = 24
MAX_SUGGESTIONS = 12
MERCHANT = re.compile(r"^(?:merchant|المتجر)\s*:\s*(.+)$", re.IGNORECASE)
SECONDARY = re.compile(r"^(?:equivalent|secondary total)\b", re.IGNORECASE)
ROUNDING = re.compile(r"^(?:rounding|تقريب)(?:\s*:\s*|\s+|$)(.*)$", re.IGNORECASE)
BARCODE = re.compile(r"\s*\[barcode:\s*([0-9]{8}|[0-9]{12,14})\]$", re.IGNORECASE)
MANUAL_VIEWS = ("wide", "close")
SUGGESTED_VIEWS = ("auto", "unknown")


@dataclass
class CapturedRow:
    barcode: str | None
    sources: list[dict]
    item: dict


def ordered_segments(session: dict) -> list[dict]:
    if not isinstance(session, dict) or session.keys() != {
        "schema_version", "approved", "session_id", "source", "expected_segments", "segments",
    } or type(session["schema_version"]) is not int or session["schema_version"] != 1 or session["approved"] is not True:
        raise ValueError("An approved version 1 receipt session is required")
    check_id(session["session_id"])
    if session["source"] not in ("camera_photo", "screenshot"):
        raise ValueError("Invalid receipt session source")
    expected, segments = session["expected_segments"], session["segments"]
    if type(expected) is not int or not 1 <= expected <= MAX_SEGMENTS:
        raise ValueError("Invalid expected segment count")
    if not isinstance(segments, list) or len(segments) > 2 * MAX_SEGMENTS:
        raise ValueError("Invalid segment list")
    by_id, by_ordinal = {}, {}
    fields = {"segment_id", "ordinal", "view", "start_row", "text"}
    for segment in segments:
        if not isinstance(segment, dict) or segment.keys() not in (fields, fields | {"layout"}):
            raise ValueError("Invalid segment fields")
        segment_id, ordinal = segment["segment_id"], segment["ordinal"]
        check_id(segment_id)
        if type(ordinal) is not int or not 1 <= ordinal <= expected:
            raise ValueError("Invalid segment ordinal")
        start, transcript = segment["start_row"], segment["text"]
        if segment["view"] not in MANUAL_VIEWS + SUGGESTED_VIEWS or (
            start is not None and (type(start) is not int or not 1 <= start <= MAX_LINES)
        ):
            raise ValueError("Invalid segment view or position")
        if "layout" in segment:
            layout = segment["layout"]
            if (not isinstance(layout, dict) or not layout.keys() <= {"coverage", "shape"}
                    or layout.get("coverage", "unknown") not in ("full_receipt", "partial", "unknown")
                    or layout.get("shape", "unknown") not in ("wide", "tall", "unknown")):
                raise ValueError("Invalid coarse segment layout")
        if not isinstance(transcript, str) or len(transcript.encode("utf-8")) > MAX_TEXT_BYTES:
            raise ValueError("Invalid segment text size")
        if len(transcript.splitlines()) > MAX_LINES:
            raise ValueError("Too many segment lines")
        if segment_id in by_id and by_id[segment_id] == segment:
            continue
        if segment_id in by_id or ordinal in by_ordinal:
            raise ValueError("Conflicting segment replay")
        by_id[segment_id] = by_ordinal[ordinal] = segment
    return [by_ordinal[key] for key in sorted(by_ordinal)]


def reference(segment: dict, line: int | None = None) -> dict:
    return {key: segment[key] for key in ("segment_id", "ordinal", "view")} | {"line": line}


def capture(segment: dict) -> tuple[str | None, list, dict]:
    merchant = None
    lines, barcodes = [], {}
    summaries = {name: [] for name in ("total", "subtotal", "discount", "tax", "fees", "rounding")}
    for number, text in enumerate(segment["text"].splitlines(), 1):
        line = normalize_line(text)
        if not line or SECONDARY.match(line):
            continue
        if match := MERCHANT.fullmatch(line):
            merchant = match[1].casefold()
        elif match := ROUNDING.fullmatch(line):
            summaries["rounding"].append(match[1])
        elif INCLUDED_TAX.match(line):
            summaries["tax"].append("")
        elif match := SUMMARY.fullmatch(line):
            summaries[SUMMARY_LABELS[match[1].lower()]].append(match[2])
        elif not METADATA.match(line):
            if match := BARCODE.search(line):
                value = match[1]
                checksum = sum(int(digit) * (3 if index % 2 else 1)
                               for index, digit in enumerate(reversed(value)))
                if len(value) in (8, 12, 13, 14) and checksum % 10 == 0:
                    barcodes[number] = value
                line = line[:match.start()]
            lines.append((number, line, text.startswith((" ", "\t"))))
    return merchant, [
        (numbers, text, distinct(barcodes[n] for n in numbers if n in barcodes))
        for numbers, text in join_wrapped_lines(lines)
    ], summaries


def suggest_view(segment: dict, merchant: str | None, rows: list, amounts: dict) -> dict:
    readable = [(match, barcode) for _, text, barcode in rows
                if (match := match_item(text)) is not None and safe_label(match["label"])]
    has_total = distinct(priced(value) for value in amounts["total"]) is not None
    has_detail = any(match["quantity"] is not None or barcode is not None for match, barcode in readable)
    coverage = segment.get("layout", {}).get("coverage", "unknown")
    full, partial = coverage == "full_receipt", coverage == "partial"
    cues = [cue for present, cue in (
        (merchant, "merchant_heading"),
        (has_total, "payable_total"),
        (len(readable) >= 2, "multiple_readable_rows"),
        (has_detail, "item_detail"),
        (full, "full_coverage_hint"),
        (partial, "partial_coverage_hint"),
    ) if present]

    view = None
    wide_text = len(readable) >= 2 and has_total and (merchant or full)
    if wide_text and partial:
        cues.append("coverage_conflicts")
    elif wide_text:
        view = "wide"
    elif readable and not full and (partial or (has_detail and not merchant and not has_total)):
        view = "close"
    return {"segment_id": segment["segment_id"], "ordinal": segment["ordinal"],
            "suggested_view": view, "cues": cues or ["insufficient_cues"]}


def signature(row: CapturedRow) -> tuple:
    return row.item["description"].casefold() if row.item["description"] else None, row.item["amount_minor"]


def same_item(left: CapturedRow, right: CapturedRow) -> bool:
    name, amount = signature(left)
    return name is not None and amount is not None and (name, amount) == signature(right) and compatible(left, right)


def compatible(left: CapturedRow, right: CapturedRow) -> bool:
    left_name, left_amount = signature(left)
    right_name, right_amount = signature(right)
    left_quantity, right_quantity = left.item["quantity"], right.item["quantity"]
    pairs = ((left_name, right_name), (left_amount, right_amount), (left.barcode, right.barcode),
             (Decimal(left_quantity) if left_quantity is not None else None,
              Decimal(right_quantity) if right_quantity is not None else None),
             (left.item["unit_price_minor"], right.item["unit_price_minor"]))
    return all(a is None or b is None or a == b for a, b in pairs)


def merge(target: CapturedRow, observed: CapturedRow) -> None:
    def quality(row):
        return (
            row.item["description"] is not None,
            row.item["amount_minor"] is not None,
            row.item["reason"] != "line_total_mismatch",
            row.item["unit_price_minor"] is not None,
            row.item["quantity"] is not None,
        )

    if quality(observed) > quality(target):
        target.item = observed.item
    target.barcode = target.barcode or observed.barcode
    target.sources.extend(observed.sources)
    target.sources.sort(key=lambda source: (source["ordinal"], source["line"]))


def align(rows: list[CapturedRow], incoming: list[CapturedRow], start: int) -> bool:
    return 0 <= start <= len(rows) and all(
        compatible(current, observed) for current, observed in zip(rows[start:], incoming)
    )


def explain_remainder(candidates: list[dict], currency: str | None, remainder: int | None) -> list[dict]:
    if currency is None or not remainder:
        return []
    direction = "add" if remainder > 0 else "remove"
    if len({candidate["action"] for candidate in candidates}) == 1:
        candidates = [candidate for candidate in candidates if (
            candidate["action"] == direction and candidate["amount_minor"] <= abs(remainder)
        )]
    candidates = candidates[:MAX_CANDIDATES]
    suggestions = []
    for count in (1, 2, 3):
        for group in combinations(candidates, count):
            delta = sum(change["amount_minor"] * (1 if change["action"] == "add" else -1) for change in group)
            if delta == remainder:
                suggestions.append({"delta_minor": delta, "currency": currency, "changes": list(group)})
                if len(suggestions) == MAX_SUGGESTIONS:
                    return suggestions
    return suggestions


def assemble_rows(parsed: list[tuple[dict, list[CapturedRow]]], issues: list[dict]) -> tuple[list[CapturedRow], list]:
    wide = next(((segment, rows) for segment, rows in parsed
                 if segment["view"] == "wide" and rows), None)
    draft = list(wide[1]) if wide is not None else []
    review = []
    for segment, incoming in parsed:
        if not incoming or (wide is not None and segment is wide[0]):
            continue
        hint = segment["start_row"]
        start = None
        if hint is not None and align(draft, incoming, hint - 1):
            if wide is None or hint - 1 + len(incoming) <= len(draft):
                start = hint - 1
        if start is None and hint is None and wide is not None:
            positions = [position for position in range(len(draft) - len(incoming) + 1)
                         if align(draft, incoming, position) and any(
                             same_item(a, b) for a, b in zip(draft[position:], incoming)
                         )]
            if len(positions) == 1:
                start = positions[0]
        if start is not None:
            for left, right in zip(draft[start:], incoming):
                merge(left, right)
            draft.extend(incoming[len(draft) - start:])
            continue
        if wide is not None:
            issues.append({
                "code": "alignment_uncertain",
                "sources": [reference(segment)],
                "items": [row.item | {"row": None, "barcode": row.barcode, "sources": row.sources}
                          for row in incoming],
            })
            review.extend(("add", None, row) for row in incoming)
            continue
        if not draft:
            if hint not in (None, 1):
                issues.append({"code": "alignment_uncertain", "sources": [reference(segment)]})
            draft.extend(incoming)
            continue
        overlap = next((
            count for count in range(min(len(draft), len(incoming)), 0, -1)
            if all(same_item(a, b) for a, b in zip(draft[-count:], incoming[:count]))
        ), 0)
        if hint is None and overlap >= 2 and len({signature(row) for row in incoming[:overlap]}) >= 2:
            for left, right in zip(draft[-overlap:], incoming[:overlap]):
                merge(left, right)
            draft.extend(incoming[overlap:])
        else:
            code = "possible_duplicate" if overlap else "alignment_uncertain" if hint else "gap_or_second_receipt"
            issues.append({"code": code, "sources": [reference(segment)]})
            review.extend(("remove", len(draft) + index, row) for index, row in enumerate(incoming[:overlap], 1))
            draft.extend(incoming)
    return draft, review


def assemble_receipt(session: dict) -> dict:
    segments = ordered_segments(session)
    absent = sorted(set(range(1, session["expected_segments"] + 1)) - {segment["ordinal"] for segment in segments})
    issues = [{"code": "missing_segments", "sources": [], "ordinals": absent}] if absent else []
    summaries = {key: [] for key in ("total", "subtotal", "discount", "tax", "fees", "rounding")}
    captures, view_suggestions, merchant = [], [], None
    total_sources, rounding_sources = [], []
    for segment in segments:
        heading, rows, amounts = capture(segment)
        if heading and merchant and heading != merchant:
            issues.append({"code": "possible_second_receipt", "sources": [reference(segment)]})
            if segment["view"] in SUGGESTED_VIEWS:
                view_suggestions.append({
                    "segment_id": segment["segment_id"], "ordinal": segment["ordinal"],
                    "suggested_view": None, "cues": ["possible_second_receipt"],
                })
            continue
        if segment["view"] in SUGGESTED_VIEWS:
            view_suggestions.append(suggest_view(segment, heading, rows, amounts))
        merchant = merchant or heading
        captures.append((segment, rows))
        if amounts["total"]:
            total_sources.append(reference(segment))
        if amounts["rounding"]:
            rounding_sources.append(reference(segment))
        for key, values in amounts.items():
            summaries[key].extend(values)

    rounding_values = summaries.pop("rounding")
    currency, amounts, unclear = summarize_amounts(summaries)
    if currency is None:
        issues.append({"code": "currency_unresolved", "sources": total_sources})
        if len({price for value in summaries["total"] if (price := priced(value)) is not None}) > 1:
            issues.append({"code": "possible_second_receipt", "sources": total_sources})
    rounding = None
    if rounding_values:
        observed = []
        for value in rounding_values:
            sign = -1 if value.startswith("-") else 1
            digits = value.removeprefix("-").removeprefix("+")
            price = priced(digits)
            if price is None and currency is not None and re.fullmatch(NUMBER, digits):
                price = currency, minor(digits)
            observed.append(sign * price[1] if price is not None and price[0] == currency else None)
        rounding = distinct(observed)
        if rounding is None:
            issues.append({"code": "rounding_unresolved", "sources": rounding_sources})

    parsed = [(segment, [
        CapturedRow(barcode, [reference(segment, number) for number in numbers],
                    review_item(numbers[0], text, currency))
        for numbers, text, barcode in rows
    ]) for segment, rows in captures]
    draft, flagged = assemble_rows(parsed, issues)
    items = [row.item | {"row": index, "barcode": row.barcode, "sources": row.sources}
             for index, row in enumerate(draft, 1)]
    reconciliation = reconcile(items, amounts, unclear, rounding=rounding if rounding_values else 0)
    if issues and reconciliation["state"] == "balanced":
        reconciliation["state"] = "needs_review"
    candidates = [
        {"action": action, "amount_minor": row.item["amount_minor"], "row": index, "sources": row.sources}
        for action, index, row in flagged
        if row.item["amount_minor"] and row.item["reason"] in ("matched_keyword", "category_unknown")
    ]
    result = {
        "schema_version": 1,
        "session_id": session["session_id"],
        "source": session["source"],
        "draft": {"schema_version": 1, "currency": currency, **{key + "_minor": value for key, value in amounts.items()},
                  "rounding_minor": rounding, "items": items, "reconciliation": reconciliation},
        "totals_by_currency": {currency: amounts["total"]} if currency is not None else {},
        "issues": issues,
        "suggestions": explain_remainder(candidates, currency, reconciliation["total_remainder_minor"]),
    }
    if view_suggestions:
        result["view_suggestions"] = view_suggestions
    return result


def main() -> None:
    limit = 2 * MAX_SEGMENTS * MAX_TEXT_BYTES + 8192
    try:
        raw = sys.stdin.buffer.read(limit + 1)
        if len(raw) > limit:
            raise ValueError("Session exceeds the input limit")
        result = assemble_receipt(json.loads(raw.decode("utf-8"), object_pairs_hook=unique_keys))
    except (ValueError, RecursionError):
        sys.exit("Receipt assembly failed: invalid, unapproved or conflicting session")
    print(json.dumps(result, separators=(",", ":")))


if __name__ == "__main__":
    main()
