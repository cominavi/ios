"""A small JSON Schema (draft 2020-12) validator, standard library only.

`Scripts/check` runs in CI with no third-party packages, so the map data checks
validate against `Tools/MapData/schema/*.v1.schema.json` with this module. It
supports the keywords those schemas use and nothing more: type, const, enum,
pattern, minLength, minimum, maximum, required, properties,
additionalProperties, items, prefixItems, minItems, maxItems, uniqueItems,
$ref, allOf, anyOf, oneOf and if/then. Annotations such as `format` and
`title` are ignored. An unknown keyword is an error, so a schema change that
needs a new keyword fails loudly here instead of being skipped.
"""

from __future__ import annotations

import json
import re
from pathlib import Path
from typing import Any, Iterator
from urllib.parse import urldefrag, urljoin

IGNORED_KEYWORDS = {"$schema", "$id", "$defs", "title", "description", "format", "$comment"}
SUPPORTED_KEYWORDS = {
    "type",
    "const",
    "enum",
    "pattern",
    "minLength",
    "minimum",
    "maximum",
    "required",
    "properties",
    "additionalProperties",
    "items",
    "prefixItems",
    "minItems",
    "maxItems",
    "uniqueItems",
    "$ref",
    "allOf",
    "anyOf",
    "oneOf",
    "if",
    "then",
}


class SchemaError(Exception):
    """The schema itself uses something this validator does not support."""


class Registry:
    """Schemas by `$id`, so `common.v1.schema.json#/$defs/x` resolves."""

    def __init__(self) -> None:
        self.by_id: dict[str, Any] = {}

    def add(self, schema: dict[str, Any]) -> None:
        self.by_id[schema["$id"]] = schema

    @classmethod
    def from_directory(cls, directory: Path) -> "Registry":
        registry = cls()
        for path in sorted(directory.glob("*.schema.json")):
            registry.add(json.loads(path.read_text(encoding="utf-8")))
        return registry

    def resolve(self, base: str, ref: str) -> tuple[str, Any]:
        url, fragment = urldefrag(urljoin(base, ref))
        if url not in self.by_id:
            raise SchemaError(f"unknown schema {url}")
        node: Any = self.by_id[url]
        for part in [p for p in fragment.split("/") if p]:
            node = node[part.replace("~1", "/").replace("~0", "~")]
        return url, node


def _type_matches(value: Any, expected: str) -> bool:
    if expected == "object":
        return isinstance(value, dict)
    if expected == "array":
        return isinstance(value, list)
    if expected == "string":
        return isinstance(value, str)
    if expected == "integer":
        return isinstance(value, int) and not isinstance(value, bool)
    if expected == "number":
        return isinstance(value, (int, float)) and not isinstance(value, bool)
    if expected == "boolean":
        return isinstance(value, bool)
    if expected == "null":
        return value is None
    raise SchemaError(f"unknown type {expected}")


def _equal(a: Any, b: Any) -> bool:
    # JSON equality: 1 == 1.0, but True != 1.
    if isinstance(a, bool) or isinstance(b, bool):
        return type(a) is type(b) and a == b
    return a == b


def _format_path(path: tuple[Any, ...]) -> str:
    text = ""
    for part in path:
        text += f"[{part}]" if isinstance(part, int) else (f".{part}" if text else str(part))
    return text or "(root)"


class Validator:
    def __init__(self, registry: Registry, schema_id: str) -> None:
        self.registry = registry
        self.schema_id = schema_id

    def errors(self, instance: Any) -> list[tuple[tuple[Any, ...], str]]:
        """Every problem as `(path, message)`; empty when the instance is valid."""
        schema = self.registry.by_id[self.schema_id]
        return list(self._validate(instance, schema, self.schema_id, ()))

    def is_valid(self, instance: Any, schema: Any, base: str) -> bool:
        return next(iter(self._validate(instance, schema, base, ())), None) is None

    def _validate(
        self, value: Any, schema: Any, base: str, path: tuple[Any, ...]
    ) -> Iterator[tuple[tuple[Any, ...], str]]:
        if schema is True:
            return
        if schema is False:
            yield path, "is not allowed here"
            return
        unknown = set(schema) - SUPPORTED_KEYWORDS - IGNORED_KEYWORDS
        if unknown:
            raise SchemaError(f"unsupported keywords {sorted(unknown)}")

        if "$ref" in schema:
            ref_base, target = self.registry.resolve(base, schema["$ref"])
            yield from self._validate(value, target, ref_base, path)

        if "type" in schema:
            types = schema["type"] if isinstance(schema["type"], list) else [schema["type"]]
            if not any(_type_matches(value, t) for t in types):
                yield path, f"must be of type {' or '.join(types)}"
                return
        if "const" in schema and not _equal(value, schema["const"]):
            yield path, f"must be {json.dumps(schema['const'], ensure_ascii=False)}"
        if "enum" in schema and not any(_equal(value, option) for option in schema["enum"]):
            options = ", ".join(json.dumps(o, ensure_ascii=False) for o in schema["enum"])
            yield path, f"must be one of {options}; found {json.dumps(value, ensure_ascii=False)}"

        if isinstance(value, str):
            if "pattern" in schema and not re.search(schema["pattern"], value):
                yield path, f"{json.dumps(value, ensure_ascii=False)} does not match {schema['pattern']}"
            if "minLength" in schema and len(value) < schema["minLength"]:
                yield path, f"must have at least {schema['minLength']} characters"
        if isinstance(value, (int, float)) and not isinstance(value, bool):
            if "minimum" in schema and value < schema["minimum"]:
                yield path, f"{value} is below the minimum {schema['minimum']}"
            if "maximum" in schema and value > schema["maximum"]:
                yield path, f"{value} is above the maximum {schema['maximum']}"

        if isinstance(value, dict):
            for key in schema.get("required", []):
                if key not in value:
                    yield path, f"is missing the required property {key!r}"
            properties = schema.get("properties", {})
            for key, child in properties.items():
                if key in value:
                    yield from self._validate(value[key], child, base, path + (key,))
            additional = schema.get("additionalProperties", True)
            if additional is not True:
                for key in value:
                    if key not in properties:
                        if additional is False:
                            yield path + (key,), "is not an allowed property"
                        else:
                            yield from self._validate(value[key], additional, base, path + (key,))

        if isinstance(value, list):
            prefix = schema.get("prefixItems", [])
            for index, child in enumerate(prefix):
                if index < len(value):
                    yield from self._validate(value[index], child, base, path + (index,))
            if "items" in schema:
                for index in range(len(prefix), len(value)):
                    if schema["items"] is False:
                        yield path, f"must have at most {len(prefix)} items"
                        break
                    yield from self._validate(value[index], schema["items"], base, path + (index,))
            if "minItems" in schema and len(value) < schema["minItems"]:
                yield path, f"must have at least {schema['minItems']} items"
            if "maxItems" in schema and len(value) > schema["maxItems"]:
                yield path, f"must have at most {schema['maxItems']} items"
            if schema.get("uniqueItems"):
                seen = [json.dumps(item, sort_keys=True) for item in value]
                if len(seen) != len(set(seen)):
                    yield path, "must not repeat an item"

        for child in schema.get("allOf", []):
            yield from self._validate(value, child, base, path)
        if "anyOf" in schema:
            if not any(self.is_valid(value, child, base) for child in schema["anyOf"]):
                yield path, self._describe_alternatives("any", schema["anyOf"])
        if "oneOf" in schema:
            matches = sum(1 for child in schema["oneOf"] if self.is_valid(value, child, base))
            if matches != 1:
                yield path, self._describe_alternatives("exactly one", schema["oneOf"])
        if "if" in schema and "then" in schema:
            if self.is_valid(value, schema["if"], base):
                yield from self._validate(value, schema["then"], base, path)

    @staticmethod
    def _describe_alternatives(how: str, options: list[Any]) -> str:
        described = []
        for option in options:
            if isinstance(option, dict) and set(option) == {"required"}:
                described.append(" and ".join(option["required"]))
            elif isinstance(option, dict) and "$ref" in option:
                described.append(option["$ref"].rsplit("/", 1)[-1])
            else:
                described.append(json.dumps(option)[:60])
        return f"must match {how} of: " + "; ".join(described)


def format_path(path: tuple[Any, ...]) -> str:
    return _format_path(path)
