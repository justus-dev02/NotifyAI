"""The request of the outline title adapter, exactly as the app sends it.

The app builds it in `OutlineTitlePrompt.swift`. Both sides follow
`NotifyAITests/OutlineTitlePrompt.json`: its instructions, limits and a worked example. This
module checks itself against the example on import, and `OutlineTitleAdapterTests` checks the
Swift side, so a change to the format on one side fails until both (and the adapter) follow.
"""

import json
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SPEC_PATH = ROOT / "NotifyAITests" / "OutlineTitlePrompt.json"
SPEC = json.loads(SPEC_PATH.read_text())

INSTRUCTIONS: str = SPEC["instructions"]
MAX_SUMMARY = SPEC["maximumSummaryLength"]
MAX_QUOTE = SPEC["maximumQuoteLength"]

# English names, as `Locale(identifier: "en").localizedString(forLanguageCode:)` writes them.
LANGUAGE_NAMES = {"de": "German", "en": "English", "es": "Spanish", "fr": "French", "it": "Italian"}

# Titles made of these words say nothing about the part (the instructions forbid them).
GENERIC_WORDS = {
    "de": {"besprechung", "diskussion", "meeting", "thema", "themen", "update", "teil", "abschnitt",
           "gespräch", "allgemeines", "sonstiges", "einleitung", "abschluss", "überblick", "weiteres",
           # Steps of the conversation rather than its subject.
           "prüfung", "frage", "fragen", "nachfrage", "erinnerung", "wiederholung", "weitere", "punkte",
           "infos", "informationen", "vorherigen", "konkretisierung", "klärung", "entscheidung", "zahlen"},
    "en": {"discussion", "meeting", "topic", "topics", "update", "part", "section", "conversation",
           "general", "misc", "introduction", "conclusion", "overview", "other",
           "review", "question", "questions", "follow", "points", "next", "steps", "further", "decision"},
    "es": {"discusión", "reunión", "tema", "temas", "actualización", "parte", "sección", "general"},
    "fr": {"discussion", "réunion", "sujet", "sujets", "mise", "partie", "section", "général"},
    "it": {"discussione", "riunione", "tema", "argomento", "aggiornamento", "parte", "sezione", "generale"},
}


def shortened(text: str, limit: int) -> str:
    text = text.replace("\n", " ").strip(" ")
    if len(text) <= limit:
        return text
    cut = text[:limit]
    end = cut.rfind(" ")
    return (cut[:end] if end >= 0 else cut) + " …"


def prompt(parts: list[dict], language: str) -> str:
    """`parts`: dicts with "summary" and "quote"."""
    lines = [f"Language: {LANGUAGE_NAMES.get(language, language)}"]
    for number, part in enumerate(parts, start=1):
        lines += ["", f"Part {number}", f"Summary: {shortened(part['summary'], MAX_SUMMARY)}"]
        if part["quote"]:
            lines.append(f'Quote: "{shortened(part["quote"], MAX_QUOTE)}"')
    return "\n".join(lines)


def answer(titles: list[str]) -> str:
    return "\n".join(f"{number}. {title}" for number, title in enumerate(titles, start=1))


_LINE = re.compile(r"\s*(\d+)\s*[.):]\s*(.+?)\s*")
_THINK = re.compile(r"<think>[\s\S]*?</think>")


def _cleaned(title: str) -> str:
    title = title.strip().strip("\"„“”'*")
    title = title.rstrip(".;:,")
    return title.strip(" ")


def is_usable(title: str) -> bool:
    words = title.split(" ")
    return 0 < len([w for w in words if w]) <= 6 and len(title) <= 60


def titles(response: str, count: int) -> list[str] | None:
    """Like `OutlineTitlePrompt.titles(from:count:)`: every part one usable, distinct title."""
    found: dict[int, str] = {}
    for line in _THINK.sub("", response).splitlines():
        match = _LINE.fullmatch(line)
        if not match:
            continue
        number = int(match.group(1))
        if 1 <= number <= count and number not in found:
            found[number] = _cleaned(match.group(2))
    ordered = [found[n] for n in range(1, count + 1) if n in found]
    if count == 0 or len(ordered) != count or not all(map(is_usable, ordered)):
        return None
    if len({t.lower() for t in ordered}) != count:
        return None
    return ordered


def words(text: str) -> list[str]:
    return re.findall(r"[\wÀ-ÿ]+", text.lower())


def is_generic(title: str, language: str) -> bool:
    """Whether the title is only generic words (and short connecting words)."""
    generic = GENERIC_WORDS.get(language, set()) | GENERIC_WORDS["en"]
    content = [w for w in words(title) if len(w) > 3]
    return not content or all(w in generic for w in content)


def grounded(title: str, source: str) -> bool:
    """At least one content word of the title is in the source: the same word, a shared
    beginning of four letters ("Frage" / "fragen"), or one inside the other, as German
    compounds are ("Mietfrage" / "Miete")."""
    source_words = {w for w in words(source) if len(w) > 3 or w.isdigit()}
    for word in (w for w in words(title) if len(w) > 3 or w.isdigit()):
        for other in source_words:
            if word == other or (len(word) > 3 and len(other) > 3 and (
                    word[:4] == other[:4] or (len(other) > 4 and other in word) or (len(word) > 4 and word in other))):
                return True
    return False


def _check_example() -> None:
    example = SPEC["example"]
    built = prompt(example["parts"], example["language"])
    if built != example["prompt"]:
        raise SystemExit(f"{SPEC_PATH.name}: the example's prompt differs from prompt():\n{built}")
    parsed = titles(example["response"], len(example["parts"]))
    if parsed != example["titles"]:
        raise SystemExit(f"{SPEC_PATH.name}: titles() reads {parsed}, the example says {example['titles']}")


_check_example()
