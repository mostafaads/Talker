"""Suggest review-only line items from explicitly approved receipt text."""
import argparse
from decimal import Decimal, ROUND_HALF_UP
import json
import re
import sys

from .receipts import CURRENCY, NUMBER, distinct, minor, priced, safe_label


MAX_TEXT_BYTES = 32 * 1024
MAX_LINES = 200
TRANSLATE = str.maketrans("٠١٢٣٤٥٦٧٨٩۰۱۲۳۴۵۶۷۸۹٫×", "01234567890123456789.x")
EGP_ALIAS = re.compile(r"(?<!\w)ج\s*\.\s*م\.?(?!\w)|(?<!\w)جنيه(?: مصري)?(?!\w)")
SUMMARY_LABELS = {
    "subtotal": "subtotal", "المجموع الفرعي": "subtotal",
    "total": "total", "الإجمالي": "total", "الاجمالي": "total",
    "discount": "discount", "خصم": "discount",
    "tax": "tax", "vat": "tax", "ضريبة": "tax",
    "fee": "fees", "fees": "fees", "رسوم": "fees",
}
SUMMARY = re.compile(rf"^({'|'.join(SUMMARY_LABELS)})(?:\s*:\s*|\s+|$)(.*)$", re.IGNORECASE)
INCLUDED_TAX = re.compile(r"^(?:included|inclusive)\s+(?:tax|vat)\b", re.IGNORECASE)
METADATA = re.compile(
    r"^(?:merchant|المتجر|date|تاريخ|cash|card|payment|balance|change|paid|"
    r"نقدا|نقدًا|بطاقة|الدفع|الباقي)\b|^\d{4}-\d{2}-\d{2}$",
    re.IGNORECASE,
)
PRIVATE_TEXT = re.compile(
    r"[@\\]|://|\b(?:phone|email|address|invoice|reference|ref|terminal|tracking|loyalty|"
    r"customer|transaction|receipt|tax\s*id|serial)\b|"
    r"\b(?:حساب|بطاقة|هاتف|عنوان|هوية|عميل|فاتورة|مرجع|رقم|ضريبي)\b",
    re.IGNORECASE,
)
QTY = r"[0-9]{1,4}(?:\.[0-9]{1,3})?"
MULTIPLIED = re.compile(
    rf"(?P<label>.+?) (?P<quantity>{QTY}) x (?P<unit>{NUMBER})"
    rf"(?:\s*=\s*(?P<amount>{NUMBER}))?(?: (?P<currency>{CURRENCY}))?", re.IGNORECASE,
)
PRINTED = re.compile(
    rf"(?:(?P<quantity>{QTY}) x )?(?P<label>.+?) (?P<amount>{NUMBER})(?: (?P<currency>{CURRENCY}))?",
    re.IGNORECASE,
)
MATH_FRAGMENT = re.compile(r"=|\d\s*[x@]\s*\d|\d\s*x\s+", re.IGNORECASE)
CATEGORIES = (
    (re.compile(r"\b(?:tissues?|مناديل|منديل)\b", re.IGNORECASE), "shopping", "household_supplies"),
    (re.compile(r"\b(?:chocolate|شوكولات[هة]|شكولات[هة])\b", re.IGNORECASE), "groceries", "sweets"),
)


def normalize_line(text: str) -> str:
    return " ".join(EGP_ALIAS.sub("EGP", text.translate(TRANSLATE)).split())


def match_item(text: str):
    match = MULTIPLIED.fullmatch(text)
    if match is not None:
        return match
    match = PRINTED.fullmatch(text)
    if (match is not None and (match["currency"] or "." in match["amount"])
            and not MATH_FRAGMENT.search(match["label"])):
        return match
    return None


def category_matches(description: str) -> list[tuple[str, str]]:
    return [(category, subcategory) for pattern, category, subcategory in CATEGORIES
            if pattern.search(description)]


def review_item(line: int, text: str, currency: str | None) -> dict:
    item = dict.fromkeys(("description", "quantity", "unit_price_minor", "amount_minor", "amount_source",
                          "category", "subcategory"))
    item.update(line=line, reason="unpriced_or_unsupported")
    if "$" in text:
        item["reason"] = "currency_unknown"
        return item
    match = match_item(text)
    if match is None:
        return item
    parts = match.groupdict()
    quantity = parts["quantity"]
    if quantity is not None and Decimal(quantity) <= 0:
        return item
    if currency is None or (parts["currency"] and parts["currency"].upper() != currency):
        item["reason"] = "currency_unknown" if currency is None else "currency_mismatch"
        return item

    label = parts["label"]
    description = None if PRIVATE_TEXT.search(label) else safe_label(label)
    printed = minor(parts["amount"]) if parts["amount"] is not None else None
    unit = minor(parts["unit"]) if parts.get("unit") is not None else None
    calculated = None
    if unit is not None:
        calculated = int((Decimal(quantity) * unit).to_integral_value(rounding=ROUND_HALF_UP))
    item.update(description=description, quantity=quantity, unit_price_minor=unit,
                amount_minor=printed if printed is not None else calculated,
                amount_source="printed" if printed is not None else "calculated")
    if description is None:
        item["reason"] = "unreadable_description"
    elif printed is not None and calculated is not None and printed != calculated:
        item["reason"] = "line_total_mismatch"
    else:
        suggestions = category_matches(description)
        if len(suggestions) == 1:
            item["category"], item["subcategory"] = suggestions[0]
            item["reason"] = "matched_keyword"
        else:
            item["reason"] = "category_unknown"
    return item


def reconcile(items: list[dict], amounts: dict, unclear: set[str], *, rounding: int | None = 0) -> dict:
    subtotal, total = amounts["subtotal"], amounts["total"]
    item_sum = None if total is None else sum(
        item["amount_minor"] for item in items if item["amount_minor"] is not None
    )
    subtotal_remainder = subtotal - item_sum if subtotal is not None else None
    total_remainder, subtotal_to_total = None, None
    if total is not None and rounding is not None and not unclear.intersection(("discount", "tax", "fees")):
        adjustment = (amounts["tax"] or 0) + (amounts["fees"] or 0) - (amounts["discount"] or 0) + rounding
        total_remainder = total - (item_sum + adjustment)
        if subtotal is not None:
            subtotal_to_total = total - (subtotal + adjustment)
    uncertain_items = any(item["reason"] not in ("matched_keyword", "category_unknown") for item in items)
    needs_review = rounding is None or unclear or uncertain_items or any(
        (subtotal_remainder, total_remainder, subtotal_to_total)
    )
    return {
        "state": "unknown_total" if total is None else "needs_review" if needs_review else "balanced",
        "item_sum_minor": item_sum,
        "subtotal_remainder_minor": subtotal_remainder,
        "total_remainder_minor": total_remainder,
        "subtotal_to_total_remainder_minor": subtotal_to_total,
    }


def summarize_amounts(summaries: dict[str, list[str]]) -> tuple[str | None, dict, set[str]]:
    total = distinct(priced(value) for value in summaries["total"])
    currency, total_minor = total if total is not None else (None, None)
    amounts = {"total": total_minor}
    for key in ("subtotal", "discount", "tax", "fees"):
        values = []
        for value in summaries[key]:
            value = value.removeprefix("-") if key == "discount" else value
            amount = priced(value)
            if amount is None and currency is not None and re.fullmatch(NUMBER, value):
                amount = currency, minor(value)
            values.append(amount[1] if amount is not None and amount[0] == currency else None)
        amounts[key] = distinct(values)
    unclear = {key for key in summaries if summaries[key] and amounts[key] is None}
    return currency, amounts, unclear


def join_wrapped_lines(lines: list[tuple[int, str, bool]]) -> list[tuple[tuple[int, ...], str]]:
    items = []
    index = 0
    while index < len(lines):
        number, text, _ = lines[index]
        source_lines = (number,)
        index += 1
        if index < len(lines) and not match_item(text) and safe_label(text) and not PRIVATE_TEXT.search(text):
            following_number, following, indented = lines[index]
            if indented and following_number == number + 1 and match_item(f"{text} {following}"):
                text = f"{text} {following}"
                source_lines = (number, following_number)
                index += 1
        items.append((source_lines, text))
    return items


def suggest_line_items(transcript: str) -> dict:
    """Return normalized suggestions without retaining the input transcript."""
    if not isinstance(transcript, str) or len(transcript.encode("utf-8")) > MAX_TEXT_BYTES:
        raise ValueError("Invalid receipt text size")
    source = transcript.splitlines()
    if len(source) > MAX_LINES:
        raise ValueError("Too many receipt lines")
    summaries = {key: [] for key in ("total", "subtotal", "discount", "tax", "fees")}
    lines = []
    for number, raw in enumerate(source, 1):
        line = normalize_line(raw)
        if not line:
            continue
        if INCLUDED_TAX.match(line):
            summaries["tax"].append("")
        elif match := SUMMARY.fullmatch(line):
            summaries[SUMMARY_LABELS[match[1].lower()]].append(match[2])
        elif not METADATA.match(line):
            lines.append((number, line, raw.startswith((" ", "\t"))))
    currency, amounts, unclear = summarize_amounts(summaries)
    items = [review_item(numbers[0], text, currency) for numbers, text in join_wrapped_lines(lines)]
    return {
        "schema_version": 1,
        "currency": currency,
        **{key + "_minor": value for key, value in amounts.items()},
        "items": items,
        "reconciliation": reconcile(items, amounts, unclear),
    }


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--approved", action="store_true", help="Confirm explicit approval to review text from stdin")
    args = parser.parse_args()
    if not args.approved:
        parser.error("Explicit approval is required")
    try:
        text = sys.stdin.buffer.read(MAX_TEXT_BYTES + 1).decode("utf-8")
        result = suggest_line_items(text)
    except ValueError:
        parser.exit(1, "Receipt line-item review failed: invalid UTF-8 or input limit\n")
    print(json.dumps(result, separators=(",", ":")))


if __name__ == "__main__":
    main()
