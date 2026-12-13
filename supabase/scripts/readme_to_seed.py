#!/usr/bin/env python3
"""Generate supabase/seed.sql from the prompts curated in README.md.

Usage (from the repository root):
    python3 supabase/scripts/readme_to_seed.py            # writes supabase/seed.sql
    python3 supabase/scripts/readme_to_seed.py --check    # fails if seed.sql is stale

The README stays the source of truth: every style section listed in STYLES is
parsed for its fenced prompt body, its example images and its "source:" credit.
"""
from __future__ import annotations

import argparse
import re
import sys
from dataclasses import dataclass, field
from pathlib import Path
from urllib.parse import urlparse

ROOT = Path(__file__).resolve().parents[2]
README = ROOT / "README.md"
SEED = ROOT / "supabase" / "seed.sql"

CATEGORIES = [
    # code, slug, name, description
    ("A", "editorial-business", "Editorial & Business", "Newspaper, minimal and agency-grade business decks."),
    ("B", "pop-youth-street", "Pop, Youth & Street", "Manga, magazine and street-culture styles."),
    ("C", "typography", "Typography / Font-driven", "Styles built around type pairing."),
    ("D", "artistic-avant-garde", "Artistic & Avant-Garde", "Illustration, watercolor, collage and art-driven decks."),
    ("E", "professional-premium", "Professional / Product / Premium", "Product mockups and premium tech decks."),
    ("F", "sports-high-energy", "Sports & High-energy", "Athletic, kinetic, high-contrast styles."),
]

TOOLS = [
    ("notebooklm", "NotebookLM", "https://notebooklm.google.com"),
    ("kael", "Kael.im", "https://kael.im/home"),
]

# README heading (normalised) -> (slug, title, category code, summary, tags)
STYLES: dict[str, tuple[str, str, str, str, list[str]]] = {
    "modern newspaper": ("modern-newspaper", "Modern Newspaper", "A",
        "Japanese new-economy business media look: dense editorial grid, newspaper typography.",
        ["editorial", "newspaper", "business"]),
    "sharp-edged minimalism": ("sharp-edged-minimalism", "Sharp-edged Minimalism", "A",
        "Refined minimal portfolio: top-left navigation, whitespace and a strict grid (YAML spec).",
        ["minimal", "grid", "yaml-spec"]),
    "yellow x black": ("yellow-black-editorial", "Yellow × Black Editorial", "A",
        "Yellow background, black serif type, fashion-magazine layout with stickers and handwriting.",
        ["editorial", "fashion", "bold-color"]),
    "black x orange style": ("black-orange-creative-agency", "Black × Orange Creative Agency", "A",
        "White background, black text, blood-orange accents, creative-agency typography.",
        ["agency", "minimal", "accent-color"]),
    "for seminar use, minimal text": ("seminar-minimal-text", "For Seminar Use (Minimal Text)", "A",
        "Low-text slides designed to support a live speaker.",
        ["seminar", "minimal"]),
    "manga style": ("manga-style", "Manga Style", "B",
        "Turns information into a comic strip with a story.",
        ["manga", "illustration", "storytelling"]),
    "magazine style": ("magazine-style", "Magazine Style", "B",
        "Mature-cute dusty-pink magazine editorial with cut-out photos and speech bubbles.",
        ["magazine", "pink", "editorial"]),
    "pink street-style": ("pink-street-style", "Pink Street-style", "B",
        "Pink street-culture deck with youthful, graphic energy.",
        ["street", "pink", "youth"]),
    "digital / neo / pop": ("digital-neo-pop", "Digital / Neo / Pop", "B",
        "Vitamin pop: organic shapes, bright palette, social-media friendly (YAML spec).",
        ["pop", "colorful", "yaml-spec"]),
    "mincho font + handwritten mix": ("mincho-handwritten-mix", "Mincho × Handwritten Mix", "C",
        "Elegant Mincho serif paired with handwritten notes.",
        ["typography", "japanese", "handwritten"]),
    "deformed flat persona": ("deformed-flat-persona", "Deformed Flat Persona", "D",
        "Flat illustration of slightly deformed characters, thick outlines, max three colors.",
        ["illustration", "flat", "character"]),
    "royal blue and red": ("royal-blue-red-watercolor", "Royal Blue × Red Watercolor", "D",
        "Royal blue and red watercolor art direction.",
        ["watercolor", "art"]),
    "classic / pop": ("classic-pop-sculpture-vaporwave", "Classic / Pop (Sculpture × Vaporwave)", "D",
        "Classical sculpture remixed with vaporwave and neon pop objects (YAML spec).",
        ["vaporwave", "neon", "pop-art", "yaml-spec"]),
    "tech / art / neon": ("tech-art-neon", "Tech / Art / Neon", "D",
        "Constructivist tech-art collage: 'architecture of intelligence' (YAML spec).",
        ["neon", "collage", "tech", "yaml-spec"]),
    "neo-retro dev deck / pixel-infographic editorial": ("neo-retro-dev-deck", "Neo-Retro Dev Deck / Pixel-Infographic Editorial", "D",
        "90s computer manual meets AI dev-tool marketing: pixel-art infographic editorial.",
        ["pixel-art", "retro", "developer", "infographic"]),
    "studio / mockup / premium": ("studio-mockup-premium", "Studio / Mockup / Premium", "E",
        "Apple-style device mockups with modern UI: 'showcase in perfection' (YAML spec).",
        ["mockup", "premium", "product", "yaml-spec"]),
    "anti-gravity / artifact deck": ("anti-gravity-artifact-deck", "Anti-Gravity / Artifact Deck", "E",
        "A living artifact rather than a slide deck: calm, precise, interface-like.",
        ["minimal", "product", "agents"]),
    "sports / athletic / energy": ("sports-athletic-energy", "Sports / Athletic / Energy", "F",
        "Speed, impact and heartbeat: kinetic sports styling (YAML spec).",
        ["sports", "energy", "yaml-spec"]),
}

HEADING = re.compile(r"^#{2,3}\s+(.*?)\s*$")
IMAGE = re.compile(r"!\[([^\]]*)\]\((https?://[^)\s]+)\)")
URL = re.compile(r"https?://[^\s)*\]]+")
SOURCE = re.compile(r"^\*?source:\s*(.*?)\*?\s*$", re.IGNORECASE)
LINK = re.compile(r"\[([^\]]+)\]\((https?://[^)\s]+)\)")


@dataclass
class Prompt:
    key: str
    lines: list[str] = field(default_factory=list)
    blocks: list[str] = field(default_factory=list)
    images: list[tuple[str, str]] = field(default_factory=list)
    source_url: str | None = None
    source_author: str | None = None


def normalise(heading: str) -> str:
    text = heading.replace("*", "").strip().rstrip(":").strip()
    return re.sub(r"\s+", " ", text).lower()


def parse_readme(text: str) -> list[Prompt]:
    prompts: list[Prompt] = []
    current: Prompt | None = None
    in_fence = False
    block: list[str] = []
    lines = text.splitlines()

    for i, line in enumerate(lines):
        if line.startswith("```"):
            if in_fence:
                if current is not None:
                    current.blocks.append("\n".join(block).strip("\n"))
                block = []
            in_fence = not in_fence
            continue
        if in_fence:
            block.append(line)
            continue

        m = HEADING.match(line)
        if m and normalise(m.group(1)) in STYLES:
            current = Prompt(key=normalise(m.group(1)))
            prompts.append(current)
            continue
        if current is None:
            continue

        for alt, url in IMAGE.findall(line):
            current.images.append((url, alt))

        s = SOURCE.match(line.strip())
        if s and current.source_url is None:
            rest = s.group(1).strip()
            if not rest:  # "source:" followed by the URL on the next line
                rest = next((l.strip() for l in lines[i + 1:] if l.strip()), "")
            link = LINK.search(rest)
            if link:
                current.source_author, current.source_url = link.group(1), link.group(2)
            else:
                u = URL.search(rest)
                current.source_url = u.group(0) if u else None

    missing = set(STYLES) - {p.key for p in prompts}
    if missing:
        sys.exit(f"README sections not found: {sorted(missing)}")
    return prompts


def detect_format(body: str) -> str:
    first = next((l for l in body.splitlines() if l.strip()), "")
    if ".yaml" in first:
        return "yaml"
    if re.search(r"^#\s+\S", body, re.M) or re.search(r"^\s*[-・]\s", body, re.M):
        return "markdown"
    return "plain"


def platform_and_author(url: str | None, author: str | None) -> tuple[str, str | None]:
    if not url:
        return "other", author
    host = urlparse(url).netloc.lower().removeprefix("www.")
    path = [p for p in urlparse(url).path.split("/") if p]
    if host in ("x.com", "twitter.com"):
        return "x", author or (f"@{path[0]}" if path else None)
    if host == "note.com":
        return "note", author or (path[0] if path else None)
    if host == "github.com":
        return "github", author or (path[0] if path else None)
    return "blog", author


def q(value: str | None) -> str:
    """Single-quoted SQL literal (or NULL)."""
    if value is None:
        return "null"
    return "'" + value.replace("'", "''") + "'"


def dollar(value: str) -> str:
    tag = "prompt"
    while f"${tag}$" in value:
        tag += "_"
    return f"${tag}${value}${tag}$"


def build_sql(prompts: list[Prompt]) -> str:
    out = [
        "-- GENERATED by supabase/scripts/readme_to_seed.py from README.md — do not edit by hand.",
        "-- Re-run the script after changing the README.",
        "",
        "begin;",
        "",
        "insert into public.categories (code, slug, name, description, sort_order) values",
        ",\n".join(f"  ({q(c)}, {q(s)}, {q(n)}, {q(d)}, {i})"
                   for i, (c, s, n, d) in enumerate(CATEGORIES, 1)),
        "on conflict (code) do update set slug = excluded.slug, name = excluded.name,",
        "  description = excluded.description, sort_order = excluded.sort_order;",
        "",
        "insert into public.tools (slug, name, url) values",
        ",\n".join(f"  ({q(s)}, {q(n)}, {q(u)})" for s, n, u in TOOLS),
        "on conflict (slug) do update set name = excluded.name, url = excluded.url;",
        "",
    ]

    all_tags = sorted({t for *_, tags in STYLES.values() for t in tags})
    out += [
        "insert into public.tags (slug, name) values",
        ",\n".join(f"  ({q(t)}, {q(t.replace('-', ' ').title())})" for t in all_tags),
        "on conflict (slug) do nothing;",
        "",
    ]

    for p in prompts:
        slug, title, cat, summary, tags = STYLES[p.key]
        body = "\n\n".join(b for b in p.blocks if b.strip())
        if not body:
            sys.exit(f"Section '{p.key}' has no fenced prompt body")
        fmt = detect_format(body)
        platform, author = platform_and_author(p.source_url, p.source_author)

        out += [
            f"-- {title}",
            "insert into public.prompts",
            "  (slug, title, summary, body, format, language, category_id, status,",
            "   source_platform, source_url, source_author)",
            "select",
            f"  {q(slug)}, {q(title)}, {q(summary)},",
            f"  {dollar(body)},",
            f"  '{fmt}', 'en', c.id, 'published', '{platform}', {q(p.source_url)}, {q(author)}",
            f"from public.categories c where c.code = '{cat}'",
            "on conflict (slug) do update set",
            "  title = excluded.title, summary = excluded.summary, body = excluded.body,",
            "  format = excluded.format, category_id = excluded.category_id,",
            "  source_platform = excluded.source_platform, source_url = excluded.source_url,",
            "  source_author = excluded.source_author;",
            "",
            f"delete from public.prompt_images where prompt_id = (select id from public.prompts where slug = {q(slug)});",
        ]
        if p.images:
            out += [
                "insert into public.prompt_images (prompt_id, external_url, alt_text, sort_order)",
                "select p.id, v.url, v.alt, v.ord from public.prompts p, (values",
                ",\n".join(f"  ({q(u)}, {q(a or title)}, {n})" for n, (u, a) in enumerate(p.images)),
                ") as v(url, alt, ord)",
                f"where p.slug = {q(slug)};",
            ]
        out += [
            "insert into public.prompt_tags (prompt_id, tag_id)",
            "select p.id, t.id from public.prompts p join public.tags t on t.slug in ("
            + ", ".join(q(t) for t in tags) + ")",
            f"where p.slug = {q(slug)} on conflict do nothing;",
            "insert into public.prompt_tools (prompt_id, tool_id)",
            "select p.id, t.id from public.prompts p cross join public.tools t",
            f"where p.slug = {q(slug)} on conflict do nothing;",
            "",
        ]

    out += ["commit;", ""]
    return "\n".join(out)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true", help="exit 1 if seed.sql is out of date")
    args = parser.parse_args()

    sql = build_sql(parse_readme(README.read_text(encoding="utf-8")))
    if args.check:
        if not SEED.exists() or SEED.read_text(encoding="utf-8") != sql:
            sys.exit("supabase/seed.sql is stale: run python3 supabase/scripts/readme_to_seed.py")
        print("seed.sql is up to date")
        return
    SEED.write_text(sql, encoding="utf-8")
    print(f"wrote {SEED.relative_to(ROOT)} ({len(STYLES)} prompts)")


if __name__ == "__main__":
    main()
