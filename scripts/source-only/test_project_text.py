"""Fail when a sentence or an id the project window translates is gone from the sources. Run with python3 -B; reads files only."""

from pathlib import Path
import re
import unittest


ROOT = Path(__file__).resolve().parents[2]
TABLES = ["Sources/EnvironmentKit/ProjectText.swift", "Sources/EnvironmentKit/AppFileText.swift"]
MODULES = ["Core", "AndroidKit", "SimulatorKit", "EnvironmentKit"]
ESCAPES = {"n": "\n", "t": "\t"}
# Commands, flags, files and settings a translation has to keep.
KEPT = re.compile(r"`[^`]+`|(?<![\w-])--?[a-z][\w-]+|[\w.@/-]*\w\.(?:yml|yaml|lock|json|properties|md)\b"
                  r"|\b[A-Z]+(?:_[A-Z]+)+\b|\b(?:android|ios)\.[a-z]\w+\b|node_modules|sdk\.dir|cmake\.dir")
# The window has a button for these, so a translation names it: 다시 확인 is `mobile doctor`, 종료 is `mobile down`, 실행 is
# `mobile up`, and the change plan is `mobile setup --plan`.
BUTTONS = re.compile(r"`?\bmobile (?:doctor|down|up)(?: --platform (?:android|ios))?\b`?|mobile setup(?: --plan)?")


def literals(text):
    """Every string literal with its values as {}; literals joined by + are one. Strings inside a value count on their own."""
    found, index, end = [], 0, None
    while index < len(text):
        for opening, closing in (("//", "\n"), ("/*", "*/"), ('#"', '"#'), ('"""', '"""')):
            if text.startswith(opening, index):
                index = text.index(closing, index + len(opening)) + len(closing)
                break
        else:
            if text[index] != '"':
                index += 1
                continue
            start, (value, inner, index) = index, literal(text, index)
            joined = end is not None and re.fullmatch(r"\s*\+\s*", re.sub(r"//.*", "", text[end:start]))
            if joined and found:
                found[-1] += value
            else:
                found.append(value)
            found[-1:-1] = inner
            end = index
    return found


def literal(text, index):
    value, inner, index = "", [], index + 1
    while text[index] != '"':
        if text.startswith("\\(", index):
            depth, start, index = 1, index + 2, index + 2
            while depth:
                if text[index] == '"':
                    index = literal(text, index)[2]
                    continue
                depth += {"(": 1, ")": -1}.get(text[index], 0)
                index += 1
            inner += literals(text[start:index - 1])
            value += "{}"
        elif text[index] == "\\":
            value += ESCAPES.get(text[index + 1], text[index + 1])
            index += 2
        else:
            value += text[index]
            index += 1
    return value, inner, index + 1


def table(path, name):
    text = (ROOT / path).read_text(encoding="utf-8")
    start = text.index(f"private static let {name}") if f"private static let {name}" in text else text.index(f"static let {name}")
    return text[text.index("= [\n", start):text.index("\n    ]\n", start)]


class ProjectTextTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.sources = {value for module in MODULES for path in (ROOT / "Sources" / module).rglob("*.swift")
                       if path.relative_to(ROOT).as_posix() not in TABLES
                       for value in literals(path.read_text(encoding="utf-8"))}
        # A value may stand in front of a literal, and another finding before or after it.
        cls.sources |= {"{}" + value for value in cls.sources if value.startswith(" ")}
        cls.sources |= {value.removeprefix("; ").removesuffix("{}").removesuffix(" — ") for value in cls.sources}
        cls.templates = [(value, re.compile("(.*)".join(map(re.escape, value.strip().split("{}"))) + "(.*)", re.S))
                         for value in cls.sources if " " in value.strip()]
        rows = literals(table(TABLES[0], "projectSentences"))
        cls.rows = list(zip(rows[::2], rows[1::2]))

    def written(self, sentence):
        """The literal itself, or one whose value is another literal of the sources (`storage{}: {}` with ` at {}`), or two in a row."""
        if sentence in self.sources:
            return True
        for value, template in self.templates:
            match = template.fullmatch(sentence)
            if match and all(not re.search("[A-Za-z]", part) or self.filled(part) for part in match.groups()):
                return True
        return False

    def filled(self, part):
        return part in self.sources or any("{}" in part[:cut] and "{}" in part[cut:] and part[:cut] in self.sources and part[cut:] in self.sources
                                           for cut in range(1, len(part)))

    def test_every_sentence_is_still_written_by_the_sources(self):
        self.assertGreater(len(self.rows), 300)
        self.assertEqual([core for core, _ in self.rows if not self.written(core)], [])

    def test_a_changed_sentence_is_noticed(self):
        self.assertFalse(self.written("the build stopped"))
        self.assertFalse(self.written("least free storage near {}: {}"))

    def test_every_sentence_is_listed_once(self):
        cores = [core for core, _ in self.rows]
        self.assertEqual(sorted({core for core in cores if cores.count(core) > 1}), [])

    def test_a_translation_keeps_every_value_command_and_file(self):
        lost = []
        for core, korean in self.rows:
            if core.count("{}") != korean.count("{}"):
                lost.append((core, "{}"))
            lost += [(core, kept) for kept in KEPT.findall(BUTTONS.sub("", core)) if kept.strip("`") not in korean]
        self.assertEqual(lost, [])
        # The command line says these; the window names its buttons.
        self.assertEqual([korean for _, korean in self.rows if re.search(r"mobile (?:up|down)", korean)], [])

    def test_every_named_step_is_still_an_id_of_the_sources(self):
        names = re.findall(r'^\s+"([^"]+)":', table(TABLES[0], "stepNames"), re.M)
        ids = [re.compile(re.escape(value).replace(r"\{\}", r"[a-z]+")) for value in self.sources
               if re.fullmatch(r"[\w.{}-]+", value) and value.strip("{}.")]
        self.assertGreater(len(names), 50)
        self.assertEqual([name for name in names if not any(pattern.fullmatch(name) for pattern in ids)], [])


if __name__ == "__main__":
    unittest.main()
