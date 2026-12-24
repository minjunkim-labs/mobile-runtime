"""Fail when a sentence or an id the windows translate is gone from the sources. Run with python3 -B; reads files only."""

from pathlib import Path
import re
import unittest


ROOT = Path(__file__).resolve().parents[2]
TABLES = ["Sources/EnvironmentKit/ProjectText.swift", "Sources/EnvironmentKit/AppFileText.swift"]
MODULES = ["Core", "AndroidKit", "SimulatorKit", "EnvironmentKit"]
ESCAPES = {"n": "\n", "t": "\t"}
# Commands, flags, files and settings a translation has to keep.
KEPT = re.compile(r"`[^`]+`|(?<![\w}-])--?[a-z][\w-]+|[\w.@/-]*\w\.(?:yml|yaml|lock|json|properties|md)\b"
                  r"|\b[A-Z]+(?:_[A-Z]+)+\b|\b(?:android|ios)\.[a-z]\w+\b|node_modules|sdk\.dir|cmake\.dir")
# The window has a button for these, so a translation names it: 다시 확인 is `mobile doctor`, 종료 is `mobile down`, 실행 is
# `mobile up`, and the change plan is `mobile setup --plan`.
BUTTONS = re.compile(r"`?\bmobile (?:doctor|down|up)(?: --platform (?:android|ios))?\b`?|mobile setup(?: --plan)?")


# A sentence that no literal says on its own: the literal it starts from, then what stands in each of its values, in order.
# What is left over follows it.
COMPOSED = {
    "least free storage at {}: {}": ("least free storage{}: {}", " at {}"),
    "least free storage: {}": ("least free storage{}: {}", ""),
    "unknown key: {}": ("unknown {}: {}", "key"),
    "unknown keys: {}": ("unknown {}: {}", "keys"),
    "native iOS at {}/": ("{} at {}/", "native iOS"),
    "native Android at {}/": ("{} at {}/", "native Android"),
    "`{}` did not report a version, and this project declares no Node version — mobile cannot tell whether the one here would do":
        ("{}, and this project declares no Node version — mobile cannot tell whether the one here would do", "`{}` did not report a version"),
    "Use npm {}, then re-run mobile doctor.": ("Use {} {}, then re-run mobile doctor.", "npm"),
    "Use pnpm {}, then re-run mobile doctor.": ("Use {} {}, then re-run mobile doctor.", "pnpm"),
    "Use yarn {}, then re-run mobile doctor.": ("Use {} {}, then re-run mobile doctor.", "yarn"),
    "the compatibility matrix has no row for react-native {} from {} (it covers {})":
        ("the compatibility matrix has no row for react-native {}{}", "{} from {}", " (it covers {})"),
    "`{}` at the workspace root is what picks it.": ("`{}`{} is what picks it.", "{}", " at the workspace root"),
    "`{}` is what picks it.": ("`{}`{} is what picks it.", "{}", ""),
    "multiple compatible installed AVDs: {}": ("multiple compatible {} AVDs: {}", "installed"),
    "multiple compatible running AVDs: {}": ("multiple compatible {} AVDs: {}", "running"),
    "missing SDK Platform android-{}": ("missing {}", "SDK Platform android-{}"),
    "missing Build Tools {}": ("missing {}", "Build Tools {}"),
    "missing NDK {}": ("missing {}", "NDK {}"),
    "missing CMake {}": ("missing {}", "CMake {}"),
    "missing Platform-Tools/adb": ("missing {}", "Platform-Tools/adb"),
    "missing Platform-Tools/adb, {}": ("missing {}", "Platform-Tools/adb", ", ", "{}"),
    "missing Android Emulator": ("missing {}", "Android Emulator"),
    "missing Android Emulator, {}": ("missing {}", "Android Emulator", ", ", "{}"),
    "missing executable {}gradlew": ("missing {}", "executable ", "{}gradlew"),
    "missing executable {}gradlew, {}": ("missing {}", "executable ", "{}gradlew", ", ", "{}"),
    "missing {}gradle/wrapper/gradle-wrapper.jar": ("missing {}", "{}gradle/wrapper/gradle-wrapper.jar"),
    "missing {}gradle/wrapper/gradle-wrapper.jar, {}": ("missing {}", "{}gradle/wrapper/gradle-wrapper.jar", ", ", "{}"),
    "missing {}gradle/wrapper/gradle-wrapper.properties": ("missing {}", "{}gradle/wrapper/gradle-wrapper.properties"),
    "packager-status:running, with no project root header": ("{}, with no project root header", "packager-status:running"),
    "{} from {} ({} operation {}) is still running on this device after its run finished: {}":
        ("{} is still running on this device after its run finished: {}", "{} from {} ({} operation {})"),
    "{} from {} ({} operation {}) is still running on this device after its run finished: {} pid {} on {}":
        ("{} is still running on this device after its run finished: {}", "{} from {} ({} operation {})", "{} pid {} on {}"),
    "{} from {} ({} operation {}) may still be running; it could not be observed: {}. The claim stays at {}":
        ("{} may still be running; it could not be observed: {}. The claim stays at {}", "{} from {} ({} operation {})"),
    "codesign strict verification passed": ("codesign strict verification {}", "passed"),
    "codesign strict verification failed": ("codesign strict verification {}", "failed"),
    "signing team unknown, profile team {}": ("signing team {}, profile team {}", "unknown"),
    "signing certificate is in the profile": ("signing certificate {} in the profile", "is"),
    "signing certificate is not in the profile": ("signing certificate {} in the profile", "is not"),
    "UDID {} is among the profile's {} devices": ("UDID {} is {}among the profile's {} devices", "{}", ""),
    "UDID {} is not among the profile's {} devices": ("UDID {} is {}among the profile's {} devices", "{}", "not "),
    "app {}; device unknown": ("app {}; device {}", "{}", "unknown"),
    "connection not contacted: the device is not paired with this Mac": ("connection {}", "not contacted: the device is not paired with this Mac"),
    "connection unreachable: {}": ("connection {}", "unreachable: ", "{}"),
}
COMPOSED |= {f"{said} ({end}({{}})){rest}": (f"{said} ({{}})", f"{end}({{}})", *filter(None, [rest])) for end in ("exited", "signaled")
             for said, rest in (("Pinned artifact download failed", ""), ("expo prebuild failed", ""), ("expo prebuild failed", ": {}"))}
COMPOSED |= {f"The device is {state} now. Nothing was run.": ("The device is {} now. Nothing was run.", state) for state in ("running", "stopped", "transitioning")}
COMPOSED |= {f"The action returned, but the device was observed as {state}.": ("The action returned, but the device was observed as {}.", state)
             for state in ("running", "stopped", "transitioning", "absent")}
COMPOSED |= {f"{subject} {state}": (subject + " {}", state) for subject, states in
             (("pairing", ("paired", "unpaired", "unknown")), ("Developer Mode", ("enabled", "disabled", "unknown")), ("connection", ("connected", "disconnected", "unknown")))
             for state in states}
# Swift's name of a case, and what devicectl says.
OUTSIDE = {"exited({})", "signaled({})", "transitioning", "unpaired", "disabled", "disconnected"}


def composed(template, *values):
    said, *parts = template.split("{}")
    for index, part in enumerate(parts):
        said += (values[index] if index < len(values) else "{}") + part
    return said + "".join(values[len(parts):])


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


def forms(value):
    """What a literal says once it is on screen: a value may stand in front of or behind it, and another finding beside it."""
    said = {value, *value.split("; ")}
    said |= {"{}" + part for part in said if part.startswith(" ")}
    said |= {part + "{}" for part in said if part.endswith(": ")}
    return said | {part.removesuffix("{}").removesuffix(" — ") for part in said} | {part.strip() for part in said}


class ProjectTextTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.literals = {value for module in MODULES for path in (ROOT / "Sources" / module).rglob("*.swift")
                        if path.relative_to(ROOT).as_posix() not in TABLES
                        for value in literals(path.read_text(encoding="utf-8"))}
        cls.sources = set().union(*map(forms, cls.literals))
        cls.rows = []
        for path, name in ((TABLES[0], "projectSentences"), (TABLES[1], "sentences"), (TABLES[1], "conditions")):
            found = literals(table(path, name))
            cls.rows += zip(found[::2], found[1::2])

    def written(self, sentence, without=()):
        """A literal says it, or the one that `COMPOSED` names does with other literals as its values. No other literal counts:
        one like `{}: {}` fits every sentence, also one whose source is gone. `without`: literals to leave out."""
        sources = set().union(*map(forms, self.literals - set(without))) if without else self.sources
        if sentence in sources:
            return True
        parts = COMPOSED.get(sentence)
        return parts is not None and parts[0] in sources and composed(*parts) == sentence and all(
            value in sources or value in OUTSIDE or value.strip("{}") in sources for value in parts[1:] if re.search("[A-Za-z]", value))

    def test_every_sentence_is_still_written_by_the_sources(self):
        self.assertGreater(len(self.rows), 300)
        self.assertEqual([core for core, _ in self.rows if not self.written(core)], [])

    def test_a_changed_sentence_is_noticed(self):
        self.assertFalse(self.written("the build stopped"))
        self.assertFalse(self.written("least free storage near {}: {}"))

    def test_the_sentence_that_several_rows_end_with_is_still_written(self):
        shared = re.search(r'reexport = \(core: "([^"]+)"', (ROOT / TABLES[1]).read_text(encoding="utf-8"))
        self.assertIsNotNone(shared)
        self.assertTrue(self.written(shared.group(1)))

    def test_no_other_sentence_stands_in_for_one_that_is_gone(self):
        for row in ["{}, node_modules missing", "ruby is not on PATH", "tools from {}", "free storage could not be measured for {}: {}",
                    "missing Build Tools {}", "The IPA is truncated.", "unknown key: {}"]:
            said = {value for value in self.literals if row in forms(value) or COMPOSED.get(row, (None,))[0] in forms(value)}
            self.assertTrue(said and self.written(row))
            self.assertFalse(self.written(row, said), row)
        self.assertEqual([row for row in COMPOSED if row not in dict(self.rows)], [])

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
        # The command line says these; the project window names its buttons. The app file window has none for them.
        project = literals(table(TABLES[0], "projectSentences"))[1::2]
        self.assertEqual([korean for korean in project if re.search(r"mobile (?:up|down)", korean)], [])

    def test_every_named_step_is_still_an_id_of_the_sources(self):
        names = re.findall(r'^\s+"([^"]+)":', table(TABLES[0], "stepNames"), re.M)
        ids = [re.compile(re.escape(value).replace(r"\{\}", r"[a-z]+")) for value in self.sources
               if re.fullmatch(r"[\w.{}-]+", value) and value.strip("{}.")]
        self.assertGreater(len(names), 50)
        self.assertEqual([name for name in names if not any(pattern.fullmatch(name) for pattern in ids)], [])


if __name__ == "__main__":
    unittest.main()
