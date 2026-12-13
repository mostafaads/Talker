"""Identify reviewed receipt items and suggest ledger categories without writing."""
from collections.abc import Sequence
from dataclasses import dataclass
import re
import sqlite3
from typing import NamedTuple, Protocol

from . import receipt_item_learning as learning
from .receipt_line_items import category_matches
from .receipts import valid_gtin


@dataclass(frozen=True)
class Identity:
    barcode: str | None
    merchant: str | None
    product: str | None


class ProductCategory(NamedTuple):
    category_id: str | None
    proposed_label: str | None = None


class CatalogEntry(NamedTuple):
    identity: Identity
    result: ProductCategory


class Remembered(NamedTuple):
    revision_basis: str | None = None
    revision: str | None = None
    suggestion: dict | None = None


class PublicProductLookup(Protocol):
    def lookup(self, *, barcode: str | None, product: str | None) -> Sequence[ProductCategory]:
        """Return candidates for one identifier, or raise OSError when unavailable."""
        ...


def identity(item: object) -> Identity:
    if not isinstance(item, dict) or item.keys() - {"barcode", "merchant", "product"}:
        raise ValueError("Invalid item identity")
    barcode = item.get("barcode")
    if "barcode" in item and not valid_gtin(barcode):
        raise ValueError("Invalid product barcode")
    merchant = learning.normalized_label(item["merchant"]) if "merchant" in item else None
    product = learning.normalized_label(item["product"]) if "product" in item else None
    if (merchant and not product) or not (barcode or product):
        raise ValueError("Expected a product identification field")
    return Identity(barcode, merchant, product)


def validate_request(body: object) -> tuple[Identity, str | None]:
    if not isinstance(body, dict) or "item" not in body or body.keys() - {"item", "currency"}:
        raise ValueError("Invalid first-seen request")
    currency = body.get("currency")
    if "currency" in body and (not isinstance(currency, str) or not re.fullmatch(r"[A-Z]{3}", currency)):
        raise ValueError("Invalid item currency")
    return identity(body["item"]), currency


def validate_result(category: object, label: object, categories: set[str]) -> ProductCategory:
    if category is not None and (not isinstance(category, str) or category not in categories):
        raise ValueError("Unknown receipt item category")
    if label is not None:
        if category is not None:
            raise ValueError("A category gap label requires an unmapped item")
        learning.normalized_label(label)
        label = " ".join(label.split())
    return ProductCategory(category, label)


def load_catalog(body: object, categories: set[str]) -> tuple[CatalogEntry, ...]:
    if not isinstance(body, list):
        raise ValueError("Expected a receipt product catalog array")
    entries = []
    for record in body:
        if (not isinstance(record, dict) or not {"product", "category_id"} <= record.keys()
                or record.keys() - {"product", "barcode", "merchant", "category_id", "proposed_label"}):
            raise ValueError("Invalid receipt product catalog entry")
        product = identity({key: value for key, value in record.items()
                            if key in {"barcode", "merchant", "product"}})
        result = validate_result(record["category_id"], record.get("proposed_label"), categories)
        entries.append(CatalogEntry(product, result))
    return tuple(dict.fromkeys(entries))


def remembered(db: sqlite3.Connection, item: Identity, *, category_aware: bool = False) -> Remembered:
    identities = []
    if item.barcode:
        identities.append({"barcode": item.barcode})
    if item.merchant and item.product:
        identities.append({"merchant": item.merchant, "product": item.product})
    fallback = Remembered()
    for fields in identities:
        key, basis = learning.identify(fields)
        revision, rule = learning.current(db, key)
        if rule is not None:
            return Remembered(basis, revision, learning.suggestion(db, rule, category_aware=category_aware))
        if fallback.revision_basis is None:
            fallback = Remembered(basis, revision)
    return fallback


def catalog_matches(item: Identity, catalog: Sequence[CatalogEntry]) -> tuple[str, list[ProductCategory]]:
    if item.barcode:
        exact = [entry.result for entry in catalog if entry.identity.barcode == item.barcode]
        if exact:
            return "barcode", exact
    if item.product:
        exact = [entry for entry in catalog if entry.identity.product == item.product]
        if item.merchant:
            scoped = [entry.result for entry in exact if entry.identity.merchant == item.merchant]
            if scoped:
                return "merchant_product", scoped
        return "product", [entry.result for entry in exact if entry.identity.merchant is None]
    return "barcode", []


def assess(item: Identity, currency: str | None, learned: Remembered, catalog: Sequence[CatalogEntry],
           provider: PublicProductLookup | None, categories: set[str]) -> dict:
    result = {
        "currency": currency, "status": "product_unidentified", "suggestion": None,
        "proposed_label": None, "evidence": [], "public_lookup": "not_used",
        "revision": learned.revision, "revision_basis": learned.revision_basis,
    }
    if learned.suggestion is not None:
        result.update(status="suggested", suggestion=learned.suggestion,
                      evidence=[{"source": "remembered", "match": learned.revision_basis}])
        return result

    match, candidates = catalog_matches(item, catalog)
    source = "local_catalog"
    if not candidates and item.product:
        source, match = "builtin_wording", "product"
        candidates = [ProductCategory(category) for category in dict.fromkeys(
            category for category, _ in category_matches(item.product)
        )]
    if not candidates and provider is not None:
        source, match = "public_lookup", "barcode" if item.barcode else "product"
        try:
            candidates = [validate_result(*candidate, categories) for candidate in provider.lookup(
                barcode=item.barcode, product=None if item.barcode else item.product,
            )]
        except (OSError, ValueError, TypeError):
            result["public_lookup"] = "unavailable"
            return result
        result["public_lookup"] = "matched" if candidates else "no_match"
    if not candidates:
        return result

    result["evidence"] = [{"source": source, "match": match}]
    if len(candidates) > 1:
        result["status"] = "product_ambiguous"
    else:
        category, label = candidates[0]
        if category is None:
            result.update(status="category_gap", proposed_label=label)
        else:
            result.update(status="suggested", suggestion={
                "category_id": category, "reason": f"first_seen_{source}", "rule_version": None,
            })
    return result
