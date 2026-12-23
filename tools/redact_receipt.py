import argparse
import re
from pathlib import Path

PATTERNS = [
    (re.compile(r"\b\d{6}-?\d{2}-?\d{4}\b"), "[IC]"),
    (re.compile(r"[\w.+-]+@[\w-]+(\.[\w-]+)+"), "[EMAIL]"),
    (re.compile(r"(?<!\d)(\+?60|0)[\s-]?\d{1,2}[\s-]?\d{3,4}[\s-]?\d{3,4}(?!\d)"), "[PHONE]"),
    (re.compile(r"\b(?:\d[ -]?){13,19}\b"), "[CARD]"),
    (re.compile(r"(?:[*xX•]{2,4}[ -]?)+\d{4}\b"), "[CARD]"),
    (re.compile(r"(?i)\b(acc(?:ount)?(?:\s*(?:no|number|num))?|a/c|ref(?:erence)?(?:\s*(?:no|number|id))?|"
                r"trans(?:action)?(?:\s*(?:no|id))?|order(?:\s*(?:no|id|number))?|invoice(?:\s*(?:no|number))?|"
                r"receipt(?:\s*(?:no|number))?|booking(?:\s*id)?)\s*[:#.-]?\s*[A-Za-z0-9-]{5,}"),
     r"\1: [REF]"),
    (re.compile(r"(?<![\d.,])\d{9,}(?![\d.,])"), "[NUM]"),
    (re.compile(r"(?i)\b(?:no\.?\s*\d+[A-Za-z]?,?\s*)?(?:jalan|jln|lorong|lrg|taman|persiaran|lebuh|kampung|kg)\b[^\n]{0,80}"),
     "[ADDRESS]"),
    (re.compile(r"\b\d{5}\b(?=\s+[A-Z][a-z]+)"), "[POSTCODE]"),
]


def redact(text, names):
    for pattern, repl in PATTERNS:
        text = pattern.sub(repl, text)
    for n in sorted(filter(None, names), key=len, reverse=True):
        text = re.sub(re.escape(n), "[NAME]", text, flags=re.I)
    return text


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("path", help="a .txt file or a folder of .txt files")
    ap.add_argument("--out", default="redacted", help="output folder")
    ap.add_argument("--name", action="append", default=[], help="a name to remove; repeat for variants")
    args = ap.parse_args()

    src = Path(args.path)
    files = [src] if src.is_file() else sorted(src.glob("*.txt"))
    out = Path(args.out)
    out.mkdir(parents=True, exist_ok=True)

    for f in files:
        clean = redact(f.read_text(encoding="utf-8", errors="ignore"), args.name)
        (out / f.name).write_text(clean, encoding="utf-8")
        print(f"redacted {f.name}")


if __name__ == "__main__":
    main()