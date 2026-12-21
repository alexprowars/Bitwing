#!/usr/bin/env python3
"""Offline coverage report. The Swift process only receives arrays of paths."""
import argparse
import json
import re
import subprocess
from collections import Counter
from pathlib import Path

HERE = Path(__file__).resolve().parent
LOCAL = HERE.parents[1] / "Local"
SETS = ("movies.json", "series.json", "edge-movies.json", "edge-series.json")
PRIMARY = {"episode", "movie", "part", "review"}
REASONS = {
    "missingTitle": "нет названия", "shortTitle": "короткое обозначение",
    "missingYear": "нет года", "yearConflict": "годы файла и каталога расходятся",
    "ambiguousYear": "год неоднозначен", "missingSeason": "нет сезона",
    "seasonConflict": "разные сезоны в пути", "inferredSeason": "сезон предположен по соседям",
    "missingEpisode": "нет номера серии", "absoluteNumber": "сквозные номера",
    "ambiguousNumber": "неоднозначный номер", "fractionalNumber": "дробная серия",
    "multipleEpisodes": "несколько серий в файле", "special": "нулевой номер или спецвыпуск",
    "mixedContent": "смешанная раздача", "duplicateNumber": "повтор номера",
    "ambiguousPart": "неясное разбиение на части", "unmatchedSubtitle": "субтитры без пары",
    "category": "роль расходится с разделом", "listingYear": "год расходится с заголовком",
    "listingSeason": "сезоны расходятся с заголовком", "disc": "диск или образ",
    "noVideo": "нет основного видео",
}
STATES = {"full": "Полностью", "partial": "Частично", "unresolved": "Не разобрано", "disc": "Диск"}


def load(path):
    return json.loads(path.read_text(encoding="utf-8"))


def run(binary, releases):
    paths = [[file["path"] for file in row["files"]] for row in releases]
    payload = "".join(json.dumps(group, ensure_ascii=False) + "\n" for group in paths)
    output = subprocess.run([binary, "--batch"], input=payload, stdout=subprocess.PIPE,
                            encoding="utf-8", check=True).stdout
    groups = [json.loads(line) for line in output.split("\n") if line]
    if len(groups) != len(paths):
        raise ValueError("Wrong number of releases")
    for group, original in zip(groups, paths):
        if [item["path"] for item in group] != original:
            raise ValueError("Output order or path changed")
        for item in group:
            link = item.get("videoIndex")
            if link is not None and not (0 <= link < len(group) and group[link]["role"] in PRIMARY):
                raise ValueError(f"Bad subtitle link: {item}")
    return groups


def check_order(binary, releases, parsed):
    reversed_rows = [{"files": list(reversed(row["files"]))} for row in releases]
    for row, original, flipped in zip(releases, parsed, run(binary, reversed_rows)):
        for expected, item in zip(original, reversed(flipped)):
            if "videoIndex" in item:
                item["videoIndex"] = len(original) - 1 - item["videoIndex"]
            if item != expected:
                raise ValueError(f'Order-sensitive result in {row["id"]}: {item!r} != {expected!r}')


def reference(row, media):
    # Independent comparisons only. Do not copy missing fields from the heading.
    text = row["title"]
    if row["kind"] == "movie":
        year = re.search(r"\(((?:18|19|20)\d{2})(?=[) /,–-])", text)
        if year and len(media) == 1 and media[0]["role"] == "movie":
            return "listingYear", int(year[1]), media[0].get("year") or media[0].get("folderYear")
    else:
        span = re.search(r"\[s(\d{1,2})(?:-s?(\d{1,2}))?(?=[+\] ])", text, re.I)
        if not span:
            span = re.search(r"\[(\d{1,2})(?:-(\d{1,2}))?[xх]\d", text, re.I)
        if span:
            expected = list(range(int(span[1]), int(span[2] or span[1]) + 1))
            actual = sorted({x["season"] for x in media if x["role"] == "episode" and "season" in x})
            if any(x.get("season") is None for x in media if x["role"] == "episode"):
                actual = None
            return "listingSeason", expected, actual or None
    return None, None, None


def compatible(kind, item):
    if kind == "movie":
        return item["role"] in {"movie", "part"}
    return item["role"] == "episode"


def candidate(kind, item):
    if not compatible(kind, item) or not item.get("title"):
        return False
    if kind == "series":
        return item.get("episode") is not None or item.get("absolute") is not None
    return True


def classify(row, group):
    media = [x for x in group if x["role"] in PRIMARY]
    kind = row["kind"]
    field, expected, actual = reference(row, media)
    audit = "notApplicable" if field is None else (
        "missing" if actual is None else "match" if actual == expected else "mismatch")
    for x in media:
        reasons = list(x["issues"])
        if x["role"] != "review" and not compatible(kind, x):
            reasons.append("category")
        if audit == "mismatch":
            reasons.append(field)
        x["reasons"] = reasons
        if not candidate(kind, x):
            x["status"] = "unresolved"
        elif reasons:
            x["status"] = "partial"
        else:
            x["status"] = "full"
    reasons = sorted({reason for x in media for reason in x["reasons"]})
    if media:
        status = max((x["status"] for x in media), key=list(STATES).index)
    elif any(x["role"] == "disc" for x in group):
        status, reasons = "disc", ["disc"]
    else:
        status, reasons = "unresolved", ["noVideo"]
    return {**row, "status": status, "reasons": reasons, "audit": audit, "field": field,
            "expected": expected, "actual": actual, "files": group}


def validate(releases, labels):
    index = {(r["dataset"], r["id"]): r for r in releases}
    checks = []
    for case in labels:
        row = index[case["dataset"], case["id"]]
        group = row["files"]
        item = group[case["fileIndex"]]
        if item["path"] != case["path"]:
            raise ValueError(f"Stale label {case}")
        observed = {}
        for key, value in case["expected"].items():
            if key == "keep":
                tokens = [item.get("title", ""), item.get("unresolvedNumber", "")]
                actual = value if any(value in text for text in tokens) else None
            elif key == "distinctFrom":
                other = group[value]
                def identity(x):
                    title = re.sub(r"\W+", "", x.get("title", "").casefold())
                    return ("series" if x["role"] == "episode" else "movie", title)
                distinct = item.get("title") and other.get("title") and identity(item) != identity(other)
                actual = value if distinct else None
            elif key == "listingYear":
                actual = row["expected"] if row["field"] == key else None
            elif key == "review":
                actual = bool(item["issues"]) or row["audit"] == "mismatch"
            else:
                actual = item.get(key)
            observed[key] = actual
        checks.append({**case, "actual": observed, "passed": case["expected"] == observed})
    return checks


def stats(rows):
    paths = [x for row in rows for x in row["files"]]
    media = [x for x in paths if x["role"] in PRIMARY]
    releases = Counter(r["status"] for r in rows)
    return {
        "releases": len(rows), "paths": len(paths), "primaryVideos": len(media),
        "roles": Counter(x["role"] for x in paths),
        "byRelease": releases, "byFile": Counter(x["status"] for x in media),
        "candidateReleases": releases["full"] + releases["partial"],
        "onlyReason": Counter(r["reasons"][0] for r in rows if len(r["reasons"]) == 1),
        "beforeHeading": sum(bool(r["status"] == "full" or
            (r["status"] == "partial" and set(r["reasons"]) <= {"listingYear", "listingSeason"})) for r in rows),
        "reasons": Counter(reason for r in rows for reason in r["reasons"]),
        "subtitleLinks": sum("videoIndex" in x for x in paths),
        "audit": {field: Counter(r["audit"] for r in rows if r["field"] == field)
                  for field in ("listingYear", "listingSeason")},
    }


def pct(n, total):
    return f"{100 * n / total:.1f}%".replace(".", ",") if total else "—"


def fraction(n, total):
    return f"{n}/{total} ({pct(n, total)})"


def summarize(groups, checks):
    total = groups["Все"]
    passed = sum(c["passed"] for c in checks)
    summary = [
        "# Проверка парсера имён на Rutor", "",
        f'Проверено {total["releases"]} раздач, {total["paths"]} путей, {total["primaryVideos"]} основных видео. '
        f'Ручные примеры из expectations.json — {fraction(passed, len(checks))}.',
        "",
        "Парсер получает только пути одной раздачи. После разбора сравниваем тип с разделом, год одиночного фильма и набор сезонов с явными указаниями в заголовке. Расхождение с разделом или заголовком требует проверки. В самих публикациях тоже бывают ошибки. К TMDB обращений нет. Это покрытие полей, точность определения произведения здесь не измеряется.",
        "",
        "## Раздачи", "",
        "| Набор | Всего | Есть кандидаты для всех видео | Полностью до сверки заголовка | Полностью после сверки | Частично | Не разобрано | Диски |",
        "|---|---:|---:|---:|---:|---:|---:|---:|"]
    for name, g in groups.items():
        n, b = g["releases"], g["byRelease"]
        summary.append(f'| {name} | {n} | {fraction(g["candidateReleases"], n)} | {fraction(g["beforeHeading"], n)} | {fraction(b["full"], n)} | {b["partial"]} | {b["unresolved"]} | {b["disc"]} |')
    summary.extend(["",
        "В первых трёх строках учтены обычная и сложная выборки. Ниже они разделены. Статус раздачи определяется по худшему результату среди её основных видео. Итоги включают диски. Сэмплы, дополнения, субтитры и служебные файлы учитываются отдельно.",
        "",
        "- **Полностью** — для фильма есть название и год из файла или папки, для серии есть название, сезон и номер. У всех основных видео подходящая роль и нет предупреждений.",
        "- **Частично** — все основные видео имеют кандидата по названию и типу, у эпизодов есть хотя бы номер серии или сквозной номер. Остались пропуск или предупреждение. Колонка с кандидатами объединяет полные и частичные результаты.",
        "- **Не разобрано** — хотя бы для одного основного видео нет названия, роли, совместимой с разделом, или номера эпизода. Сюда входят смешанные раздачи и дробная нумерация.",
        "- **Диски** — BDMV, VIDEO_TS или ISO без отдельных основных видео. Дисковая структура распознана, поиск фильма по ней не оценивался.",
        "",
        "## Основные видео", "",
        "| Набор | Всего | Полностью | Частично | Не разобрано |",
        "|---|---:|---:|---:|---:|"])
    for name, g in groups.items():
        n, b = g["primaryVideos"], g["byFile"]
        summary.append(f'| {name} | {n} | {fraction(b["full"], n)} | {b["partial"]} | {b["unresolved"]} |')
    summary.extend(["", "## Что осталось уточнить", "",
        f'- Для {groups["Сериалы"]["onlyReason"]["missingSeason"]} раздач сериалов все основные видео имеют название и номер серии. Единственное предупреждение касается пропущенного сезона.',
        f'- В {groups["Кино"]["onlyReason"]["missingYear"]} раздачах кино единственное предупреждение касается пропущенного года.',
        f'- В {total["reasons"]["category"]} раздачах роль хотя бы одного видео расходится с разделом. Например, в разделе кино встречаются мини-сериалы. В смешанной раздаче оба типа могут быть распознаны верно.',
        "", "## Дополнительные проверки", "",
        "- Повторный разбор с обратным порядком файлов дал те же поля и связи субтитров для всех путей."])

    for key, label in [("listingYear","Год одиночного фильма"), ("listingSeason","Набор сезонов сериала")]:
        counts = total["audit"][key]
        summary.append(f'- {label} совпал в {counts["match"]} из {sum(counts.values())} проверок. Расхождений — {counts["mismatch"]}, пропусков — {counts["missing"]}.')
    roles = total["roles"]
    summary.extend([
        f'- Связано с видео {fraction(total["subtitleLinks"], roles["subtitle"])} субтитров. Для непроверенных вручную пар это число найденных связей.',
        f'- Дисковые структуры и образы — {roles["disc"]} путей, сэмплы — {roles["sample"]}, дополнения — {roles["extra"]}, остальные файлы — {roles["other"]}.',
        "- В ручных примерах сравниваем только заданные поля. Год из заголовка и предупреждение о его расхождении проверяются на этапе сверки. Эти примеры использовались при разработке.",
        "", "## Причины по раздачам", "", "У одной раздачи может быть несколько причин.", "",
        "| Причина | Кино | Сериалы | Всего |", "|---|---:|---:|---:|"])
    for reason, count in total["reasons"].most_common():
        summary.append(f'| {REASONS[reason]} | {groups["Кино"]["reasons"][reason]} | {groups["Сериалы"]["reasons"][reason]} | {count} |')
    summary.extend(["", "[Раздачи для проверки](problems.md) · [Все пути](results.jsonl) · [Ручная разметка и результаты](checks.json) · [Метрики](metrics.json)"])
    return "\n".join(summary) + "\n"


def problems(rows):
    lines = ["# Раздачи, требующие проверки", "",
             "Указаны все раздачи с неполным результатом. В последней колонке приведён один проблемный путь. Полный разбор каждого пути лежит в [results.jsonl](results.jsonl).", ""]
    for status in ("unresolved", "partial", "disc"):
        selected = [r for r in rows if r["status"] == status]
        lines.extend([f"## {STATES[status]} ({len(selected)})", "",
                      "| ID | Публикация | Файлов с вопросами | Причины | Пример |", "|---:|---|---:|---|---|"])
        for row in sorted(selected, key=lambda x: (x["kind"], x["reasons"], x["id"])):
            items = [x for x in row["files"] if x.get("status") in {"partial", "unresolved"}]
            example = max(items, key=lambda x: (x["status"] == status, len(x["issues"])),
                          default=next((x for x in row["files"] if x["role"] == "disc"), row["files"][0]))
            reasons = [REASONS[k] for k in row["reasons"]]
            if row["audit"] == "mismatch":
                reasons.append(f'в путях {row["actual"]}, в заголовке {row["expected"]}')
            title = row["title"].split(" | ")[0].replace("|", "¦")
            path = example["path"].replace("|", "¦").replace("`", "'")
            lines.append(f'| {row["id"]} | {title} | {len(items) or "—"} | {", ".join(reasons)} | `{path}` |')
        lines.append("")
    return "\n".join(lines)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--data", type=Path, default=LOCAL / "Datasets" / "rutor-2026-12-21")
    parser.add_argument("--out", type=Path)
    parser.add_argument("--binary", type=Path, default=HERE / ".build" / "release" / "parse-media")
    args = parser.parse_args()
    out = args.out or LOCAL / "Reports" / ("MediaNameParser-" + args.data.name)
    manifest = load(args.data / "manifest.json")
    releases = []
    for name in SETS:
        group = load(args.data / name)
        meta = manifest["sets"][name]
        if len(group) != meta["releases"] or sum(len(x["files"]) for x in group) != meta["paths"]:
            raise ValueError(f"Dataset size differs from manifest: {name}")
        for row in group:
            row.update(dataset=name, kind=manifest["catalogs"][row["category"]]["kind"])
            releases.append(row)
    if len({r["id"] for r in releases}) != len(releases):
        raise ValueError("Duplicate release ID")
    parsed = run(args.binary, releases)
    check_order(args.binary, releases, parsed)
    rows = [classify(row, group) for row, group in zip(releases, parsed)]
    labels = load(args.data / "expectations.json")
    if len(labels) != manifest["testCases"]["count"]:
        raise ValueError("Missing test cases")
    checks = validate(rows, labels)
    groups = {"Все": stats(rows),
              "Кино": stats([r for r in rows if r["kind"] == "movie"]),
              "Сериалы": stats([r for r in rows if r["kind"] == "series"])}
    for name in SETS:
        groups[name] = stats([r for r in rows if r["dataset"] == name])
    summary = summarize(groups, checks)
    out.mkdir(parents=True, exist_ok=True)
    for name, data in [("metrics.json", groups), ("checks.json", checks)]:
        (out / name).write_text(json.dumps(data, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    (out / "results.jsonl").write_text("".join(json.dumps(r, ensure_ascii=False) + "\n" for r in rows), encoding="utf-8")
    (out / "problems.md").write_text(problems(rows), encoding="utf-8")
    (out / "summary.md").write_text(summary, encoding="utf-8")
    print(summary)
    if not all(c["passed"] for c in checks):
        raise SystemExit("Failed expectations. See checks.json")


if __name__ == "__main__":
    main()
