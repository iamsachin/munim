"""Code is coloured by its language, which is told from the code itself."""

import pytest

from reader import code

PYTHON = """from google import genai

client = genai.Client(http_options={"api_version": "v1beta"})

def ask(turn):
    # One question.
    if turn is None:
        return 42
    return client.send(turn)
"""

SAMPLES = {
    "python": PYTHON,
    "javascript": "const total = items.map((item) => item.price);\nconsole.log(total === 0);\n",
    "typescript": "interface Item { price: number }\nconst total = (items: Item[]): number => 0;\n",
    "go": "\n".join(
        [
            "package main",
            "",
            "func main() {",
            "\tn, err := run()",
            "\tif err != nil {",
            "\t\tfmt.Println(n)",
            "\t}",
            "}",
            "",
        ]
    ),
    "rust": 'fn main() {\n    let mut total = 0;\n    println!("{}", total);\n}\n',
    "java": "\n".join(
        [
            "public class Main {",
            "    public static void main(String[] args) {",
            "        System.out.println(1);",
            "    }",
            "}",
            "",
        ]
    ),
    "c": '#include <stdio.h>\n\nint main(void) {\n    printf("%d", 1);\n    return 0;\n}\n',
    "cpp": "#include <iostream>\n\nint main() {\n    std::cout << 1 << std::endl;\n}\n",
    "ruby": 'def greet(name)\n  puts "Hello #{name}"\nend\n',
    "swift": "\n".join(
        [
            "import SwiftUI",
            "",
            "func greet() {",
            '    let name: String = "x"',
            "    guard let first = name.first else { return }",
            "}",
            "",
        ]
    ),
    "sql": "SELECT id, title FROM items WHERE saved = true ORDER BY id;\n",
    "html": '<div class="card"><p>Hello</p><a href="/x">x</a></div>\n',
    "css": ".card {\n  color: red;\n  padding: 4px;\n}\n",
    "bash": "$ git pull\n$ docker compose up -d && echo done\n",
    "json": '{"type": "text", "items": [1, 2, 3]}',
    "yaml": "services:\n  app:\n    image: munim\n    ports:\n      - 8000\n",
    "toml": '[project]\nname = "munim"\nversion = "1.0"\n',
    "diff": "--- a/x.py\n+++ b/x.py\n@@ -1,2 +1,2 @@\n-old\n+new\n",
}


@pytest.mark.parametrize("name", SAMPLES)
def test_a_language_is_told_from_its_code(name: str) -> None:
    assert code.language(SAMPLES[name]) == name


def test_what_is_not_plainly_a_language_is_not_guessed_at() -> None:
    assert code.language("user_input") == ""
    assert code.language("docker compose pull") == ""
    # Two lines of commands are plainly a shell's, though neither has a keyword in it.
    assert code.language("docker compose pull\ndocker compose up -d") == "bash"
    assert code.language("A sentence that happens to be in a code block.") == ""
    assert code.language("") == ""


def test_code_is_cut_into_its_parts_which_are_the_code_again() -> None:
    [block] = code.coloured([{"type": "code", "text": PYTHON}])
    assert block["lang"] == "Python"
    assert "".join(part["text"] for part in block["parts"]) == PYTHON
    kinds = {part["text"].strip(): part["kind"] for part in block["parts"]}
    assert kinds["def"] == "keyword"
    assert kinds["ask"] == "name"
    assert kinds["# One question."] == "comment"
    assert kinds["42"] == "number"
    assert kinds['"api_version"'] == "string"
    # What is nothing in particular is left without a kind, and so without a colour.
    assert any("client" in part["text"] and part["kind"] == "" for part in block["parts"])


def test_code_that_cannot_be_told_and_other_blocks_are_sent_as_they_are() -> None:
    paragraph = {"type": "paragraph", "spans": [{"text": "def not_code(): pass"}]}
    plain, long, same = code.coloured(
        [{"type": "code", "text": "user_input"}, {"type": "code", "text": PYTHON * 400}, paragraph]
    )
    assert (plain["lang"], plain["parts"], plain["text"]) == ("", [], "user_input")
    # Very long code is not lexed at all.
    assert (long["lang"], long["parts"]) == ("", [])
    assert same is paragraph
