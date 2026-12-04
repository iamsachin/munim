"""Writes the API document the iOS app's client is generated from.

Apple's generator leaves out any field that may be null, because the server's document spells
that as `anyOf: [..., {"type": "null"}]`, which it does not read. Here such a field becomes an
optional one of its own type, which is what null means to Swift. Run by `pnpm gen:api`.
"""

import json
import pathlib

HERE = pathlib.Path(__file__).parent
NULL = {"type": "null"}


def nullable(schema: object) -> bool:
    return isinstance(schema, dict) and NULL in schema.get("anyOf", [])


def plain(node: object) -> object:
    if isinstance(node, list):
        return [plain(each) for each in node]
    if not isinstance(node, dict):
        return node
    if "properties" in node and "required" in node:
        optional = {name for name, schema in node["properties"].items() if nullable(schema)}
        node = {**node, "required": [name for name in node["required"] if name not in optional]}
    if nullable(node):
        rest = [each for each in node["anyOf"] if each != NULL]
        node = {key: value for key, value in node.items() if key != "anyOf" and value is not None}
        # A reference stands alone: nothing may sit beside it.
        node = rest[0] if len(rest) == 1 and "$ref" in rest[0] else {**node, **(rest[0] if len(rest) == 1 else {"anyOf": rest})}
    return {key: plain(value) for key, value in node.items()}


if __name__ == "__main__":
    document = json.loads((HERE / "../server/openapi.json").read_text())
    (HERE / "Munim/Api/openapi.json").write_text(json.dumps(plain(document), indent=2) + "\n")

    # The check: nothing that may be null is left for the generator to drop.
    assert '"null"' not in json.dumps(plain(document))
    item = plain(document)["components"]["schemas"]["ItemOut"]
    assert "saved_at" in item["properties"] and "saved_at" not in item["required"]
