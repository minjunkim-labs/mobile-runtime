"""Fail when DESIGN.md, the brand document and the GUI code drift apart. Run with python3 -B; reads files only."""

from pathlib import Path
import re
import unittest


ROOT = Path(__file__).resolve().parents[2]
TOKENS = "Sources/RunstirDesign/DesignTokens.swift"
THEME = "Sources/RunstirDesign/Theme.swift"
BRAND = "docs/brand-assets.md"
ICON = "packaging/make-icon.swift"

# Names in DESIGN.md that Apple's frameworks declare, not this repository.
SYSTEM_NAMES = {".isHeader"}
# Section of DESIGN.md whose bare lowercase names are members of one type.
SECTION_TYPES = {"색": "RunstirPalette", "간격": "RunstirMetrics"}
# (file, number): why it may stay outside the values DESIGN.md allows.
SPACING_EXCEPTIONS = {
    ("ShellView.swift", "7"): "사이드바 줄의 높이. RunstirPrimaryButtonStyle의 위아래 여백과 같다",
    ("Parts.swift", "22"): "기기 목록의 폭을 재는 숨긴 글. 버튼 테두리와 화살표 자리다",
}

HUES = "red|orange|yellow|green|mint|teal|cyan|blue|indigo|purple|pink|brown|gray|white|black|secondary|tertiary"
RAW_STYLES = [
    (re.compile(rf"\b(?:NS)?Color\s*[.(]|\b(?:Adaptive)?RGB\(|\.(?:{HUES})\b(?!\()|(?:foregroundStyle|tint|fill|stroke)\(\s*\.primary\b"),
     "RunstirPalette의 색을 쓴다"),
    (re.compile(r"\b(?:NS)?Font\s*[.(]|\.font\(\s*\."), "RunstirFont의 역할을 쓴다"),
    (re.compile(r"\.(?:italic|bold|fontWeight|weight)\("), "기울임과 따로 준 굵기 대신 RunstirFont의 역할을 쓴다"),
]
SPACING = re.compile(r"\b(?:s|\w+S)pacing:\s*(\d[\d.]*)|\.padding\(\s*(?:(?:\.\w+|\[[^\]]*\])\s*,\s*)?(\d[\d.]*)\s*\)")


def read(path):
    return (ROOT / path).read_text(encoding="utf-8")


def swift(folder):
    return {path.relative_to(ROOT).as_posix(): path.read_text(encoding="utf-8") for path in sorted((ROOT / folder).rglob("*.swift"))}


def at(path, text, offset, message):
    return f"{path}:{text.count(chr(10), 0, offset) + 1}: {message}"


def section(design, title):
    """The start and the end of the section whose heading begins with `title`."""
    found = re.search(rf"^## {re.escape(title)}(?: \([^\n]*)?$.*?(?=^## |\Z)", design, re.M | re.S)
    return found.span() if found else (0, 0)


def members(source, type_name):
    body = re.search(rf"^public enum {type_name} \{{.*?^\}}", source, re.M | re.S)
    return set(re.findall(r"\bstatic let (\w+)", body.group())) if body else set()


def agents_errors(agents):
    if re.search(r"^\|[^|]*DESIGN\.md[^|]*\|", agents, re.M):
        return []
    return ["AGENTS.md:1: 길잡이 표에 DESIGN.md 줄이 없다. 화면을 바꾸기 전에 읽으라는 줄을 되돌린다"]


def role_errors(design, theme):
    start, end = section(design, "글자 역할")
    rows = {row.group(1): start + row.start() for row in re.finditer(r"^\| `(\w+)` \|", design[start:end], re.M)}
    fonts = members(theme, "RunstirFont")
    return ([at("DESIGN.md", design, rows[name], f"`{name}`은 RunstirFont에 없다. 표에서 지우거나 {THEME}에 맞춘다") for name in rows if name not in fonts]
            + [at("DESIGN.md", design, start, f"글자 역할 표에 RunstirFont.{name} 줄이 없다. 언제 쓰는지 더한다") for name in sorted(fonts - rows.keys())])


def name_errors(design, sources, exists):
    """Code names and file paths in backticks and links. `sources` maps paths to Swift text; `exists` answers for a path."""
    code = "\n".join(sources.values())
    declared = set(re.findall(r"\b(?:struct|enum|class|actor|protocol|typealias|func|let|var|case) (\w+)", code))
    declared |= {part for path in sources for part in path.split("/")[:-1]}
    types = {name: members(code, name) for name in ("RunstirPalette", "RunstirMetrics", "RunstirFont")}
    functions = set(re.findall(r"\bfunc (\w+)", code))
    spans = {title: section(design, title) for title in SECTION_TYPES}
    errors = []
    for found in re.finditer(r"`([^`\n]+)`|\]\((?!https?:)([^)#]+)", design):
        name = found.group(1) or found.group(2)
        if found.group(2) or re.fullmatch(r"[\w./-]+\.(?:swift|md|sh|py)", name):
            if not exists(name) and not any(path.endswith("/" + name) for path in sources):
                errors.append(at("DESIGN.md", design, found.start(), f"파일 {name}이 없다. 옮긴 경로로 고친다"))
            continue
        if name in SYSTEM_NAMES or not re.fullmatch(r"\.?[A-Za-z_][\w.]*(?:\([\w:]*\))?", name):
            continue
        parts = name.split("(")[0].strip(".").split(".")
        owner = next((SECTION_TYPES[title] for title, (start, end) in spans.items()
                      if start <= found.start() < end and len(parts) == 1 and parts[0][0].islower()), None)
        if owner and parts[0] not in functions:
            parts = [owner] + parts
        known = parts[1] in types[parts[0]] if len(parts) == 2 and parts[0] in types else all(part in declared for part in parts)
        if not known:
            errors.append(at("DESIGN.md", design, found.start(), f"코드에 `{name}`이 없다. 바뀐 이름으로 고치거나 문장을 지운다"))
    return errors


def palette(tokens):
    """Every token's (light, dark) hex; an alias has the value of the token it names."""
    values = {name: (light.upper(), dark.upper()) for name, light, dark in
              re.findall(r"static let (\w+) = AdaptiveRGB\(light: 0x(\w{6}), dark: 0x(\w{6})\)", tokens)}
    for name, target in re.findall(r"static let (\w+) = (\w+)$", tokens, re.M):
        if target in values:
            values[name] = values[target]
    return values


def color_errors(design, brand, icon, tokens):
    errors = [at("DESIGN.md", design, found.start(), "색 값을 적지 않는다. RunstirPalette의 이름을 쓴다")
              for found in re.finditer(r"#[0-9A-Fa-f]{6}\b|\b0x[0-9A-Fa-f]{6}\b", design)]
    values = palette(tokens)
    rows = {row.group(1): row for row in re.finditer(r"^\| `(\w+)` \| ([^|]*) \| ([^|]*) \|", brand, re.M)}
    for name in ("accent", "accentSoft", "onAccent"):
        if name not in rows:
            errors.append(f"{BRAND}:1: 브랜드 색 표에 `{name}` 줄이 없다. {TOKENS}의 값으로 더한다")
            continue
        for index, mode in enumerate(("라이트", "다크")):
            cell = rows[name].group(index + 2).strip()
            same = re.fullmatch(r"`(\w+)`와 같음", cell)
            shown = values.get(same.group(1), ("", ""))[index] if same else cell.strip("`#").upper()
            expected = values.get(name, ("없음", "없음"))[index]
            if shown != expected:
                errors.append(at(BRAND, brand, rows[name].start(), f"`{name}` {mode} 값이 {TOKENS}의 #{expected}와 다르다. 표를 고친다"))
    for name in ("accent", "onAccent"):
        line = re.search(rf"^let {name} = NSColor(?:(\.white)|\(srgbRed: 0x(\w\w) / 255, green: 0x(\w\w) / 255, blue: 0x(\w\w) / 255, alpha: 1\))$", icon, re.M)
        copied = "FFFFFF" if line and line.group(1) else "".join(line.groups()[1:]).upper() if line else None
        if copied != values.get(name, ("", ""))[0]:
            errors.append(at(ICON, icon, line.start() if line else 0, f"{name}이 {TOKENS}의 라이트 값과 다르다. 고치고 Runstir.icns를 다시 만든다"))
    return errors


def style_errors(path, source, allowed):
    # Comments may name a color; blanking them keeps the line numbers.
    code = re.sub(r"(?<!:)//[^\n]*", "", source)
    errors = [at(path, code, found.start(), f"`{found.group().strip()}`: {message}") for pattern, message in RAW_STYLES for found in pattern.finditer(code)]
    for found in SPACING.finditer(code):
        number = f"{float(found.group(1) or found.group(2)):g}"  # 8.0 is 8
        if number not in allowed and (Path(path).name, number) not in SPACING_EXCEPTIONS:
            errors.append(at(path, code, found.start(), f"간격 {number}은 DESIGN.md가 허락한 값({', '.join(sorted(allowed, key=int))})이 아니다. RunstirMetrics나 그 값을 쓴다"))
    return errors


def allowed_spacing(design):
    line = re.search(r"쓸 수 있는 숫자: ([\d, ]+)\.", design)
    return set(re.findall(r"\d+", line.group(1))) if line else set()


class DesignRuleTests(unittest.TestCase):
    """The repository itself keeps every rule."""

    def ok(self, errors):
        self.assertFalse(errors, "\n" + "\n".join(errors))

    def test_agents_points_at_the_design_document(self):
        self.ok(agents_errors(read("AGENTS.md")))

    def test_design_names_only_what_exists(self):
        design = read("DESIGN.md")
        self.ok(role_errors(design, read(THEME)))
        self.ok(name_errors(design, {**swift("Sources"), **swift("Tests")}, lambda path: (ROOT / path).exists()))

    def test_colors_match_the_tokens(self):
        self.ok(color_errors(read("DESIGN.md"), read(BRAND), read(ICON), read(TOKENS)))

    def test_gui_code_uses_the_tokens(self):
        allowed = allowed_spacing(read("DESIGN.md"))
        self.assertTrue(allowed, "DESIGN.md: 간격 절에 `쓸 수 있는 숫자: 0, 2.` 형식의 줄이 없다")
        files = swift("Sources/RunstirGUI")
        self.assertTrue(files)
        self.ok([error for path, source in files.items() for error in style_errors(path, source, allowed)])


class ViolationTests(unittest.TestCase):
    """Each rule catches a small sample that breaks it and passes the one that does not."""

    TOKENS = ("public enum RunstirPalette {\n    static let accent = AdaptiveRGB(light: 0x1F2328, dark: 0xF2F2F4)\n"
              "    static let accentSoft = accent\n    static let onAccent = AdaptiveRGB(light: 0xFFFFFF, dark: 0x16161A)\n}\n")
    BRAND = "| `accent` | `#1F2328` | `#F2F2F4` |\n| `accentSoft` | `accent`와 같음 | `accent`와 같음 |\n| `onAccent` | `#FFFFFF` | `#16161A` |\n"
    ICON = "let accent = NSColor(srgbRed: 0x1F / 255, green: 0x23 / 255, blue: 0x28 / 255, alpha: 1)\nlet onAccent = NSColor.white\n"

    def test_missing_agents_row(self):
        self.assertEqual(agents_errors("| `DESIGN.md` | 화면 규칙 |"), [])
        self.assertTrue(agents_errors("| `REVIEW.md` | 리뷰 |\nDESIGN.md"))

    def test_font_roles_differ_in_either_direction(self):
        theme = "public enum RunstirFont {\n    public static let title = 1\n    public static let mono = 2\n}\n"
        table = "## 글자 역할 (`RunstirFont`)\n\n| `title` | 상태 |\n"
        self.assertEqual(role_errors(table + "| `mono` | 명령 |\n", theme), [])
        self.assertIn("RunstirFont.mono", role_errors(table, theme)[0])
        self.assertTrue(role_errors(table + "| `mono` | 명령 |\n| `huge` | 없음 |\n", theme)[0].startswith("DESIGN.md:5: `huge`"))

    def test_a_section_ends_at_the_next_heading(self):
        theme = "public enum RunstirFont {\n    public static let title = 1\n}\n"
        design = "## 글자 역할 (`RunstirFont`)\n\n| `title` | 상태 |\n\n## 색\n\n| `other` | 다른 표 |\n"
        self.assertEqual(role_errors(design, theme), [])

    def test_names_and_paths_that_are_gone(self):
        sources = {"Sources/A/Kit.swift": self.TOKENS + "public enum RunstirMetrics {\n    static let padding = 20.0\n}\nfunc mark() {}\nenum Tone { case success }\n"}

        def errors(text):
            return name_errors(text, sources, lambda path: path == "docs/real.md")

        self.assertEqual(errors("`RunstirPalette.accent` `Tone.success` `mark(_:)` `Kit.swift` [a](docs/real.md#b) `-세요` `swift test`\n## 색\n`accent` `mark`\n"), [])
        # `success` is a case elsewhere, but no color of the palette here.
        for gone in ("`RunstirPalette.brand`", "`Gone`", "`gone(_:)`", "`Tone.gone`", "`Old.swift`", "[a](docs/old.md)", "## 색\n`success`", "## 간격 (`RunstirMetrics`)\n`spacing`"):
            with self.subTest(gone=gone):
                self.assertEqual(len(errors(gone)), 1)

    def test_color_copies_that_differ(self):
        self.assertEqual(color_errors("", self.BRAND, self.ICON, self.TOKENS), [])
        for design, brand, icon in [
            ("먹색 #1F2328", self.BRAND, self.ICON),
            ("", self.BRAND.replace("#F2F2F4", "#F2F2F5"), self.ICON),
            ("", self.BRAND.replace("| `onAccent`", "| onAccent"), self.ICON),
            ("", self.BRAND, self.ICON.replace("0x28", "0x29")),
            ("", self.BRAND, self.ICON.replace("NSColor.white", "NSColor.black")),
        ]:
            with self.subTest(design=design, brand=brand, icon=icon):
                self.assertEqual(len(color_errors(design, brand, icon, self.TOKENS)), 1)
        # A changed token reaches both copies; the alias row follows by itself.
        self.assertEqual(len(color_errors("", self.BRAND, self.ICON, self.TOKENS.replace("0x1F2328", "0x202020"))), 2)

    def test_raw_styles_in_gui_code(self):
        def errors(line):
            return style_errors("Sources/RunstirGUI/ShellView.swift", "// Color.red\n" + line, {"0", "8"})

        for fine in ("Text(a).font(RunstirFont.body).foregroundStyle(RunstirPalette.text.color)", "VStack(spacing: 8) {}.padding(.top, 8).padding(8)",
                     "Button(a).primary(true, enabled: b)", ".padding(RunstirMetrics.padding * 1.5)", "HStack(spacing: 8.0)", ".background(on ? RunstirPalette.accent.color : .clear)", ".padding(.vertical, 7)"):
            with self.subTest(fine=fine):
                self.assertEqual(errors(fine), [])
        for raw in ("Color(hex)", "Color.red", ".foregroundStyle(.secondary)", ".foregroundStyle(.primary)", ".tint(on ? .red : a)", "Font.system(size: 9)", ".font(.title)",
                    ".italic()", ".fontWeight(.semibold)", "HStack(spacing: 5)", "Grid(verticalSpacing: 9)", ".padding(5)", ".padding(.top, 7.5)", ".padding([.top, .leading], 3)"):
            with self.subTest(raw=raw):
                found = errors(raw)
                self.assertEqual(len(found), 1, found)
                self.assertTrue(found[0].startswith("Sources/RunstirGUI/ShellView.swift:2: "))


if __name__ == "__main__":
    unittest.main()
