"""Makes the site https://ac-dlssg.flopsy2iq.love/ in docs/.

python site/build.py            writes the pages and looks them over
python site/build.py --check    writes nothing; fails when a page is stale or a link leads nowhere
python site/build.py --release  first asks GitHub for the newest release

The first page is home.html, faq.html and the lists below; the other two are made from
docs/INSTALL*.md and README*.md. In the templates [[English||Russian]] holds both
languages and %name% a value from here. Only the standard library is needed.
"""
import argparse, hashlib, html, json, re, subprocess, sys
import base64
import datetime
from html.parser import HTMLParser
from pathlib import Path
from urllib.parse import quote, unquote, urljoin, urlsplit

SITE = Path(__file__).resolve().parent
DOCS = SITE.parent / "docs"
BASE = "https://ac-dlssg.flopsy2iq.love/"
REPO = "https://github.com/flopsy2iqq/ac-dlssg"
INDEXNOW = "c41d9e02ab7f4e6d8a15f3b07926ce58"  # public by design: proves to Bing and Yandex that this site sent the addresses
GOOGLE = ("-Y0Z1K-ymSxxKch0ijh2fshT1QVQQoes07JbuahOA78", "ViQ1H-WSIK0haH0ESqHG1y7Hru5xGmKEc_AY5QVhbGY")  # public by design: proves to Google Search Console whose site this is; keep it in the pages
PAGES = {"home": "", "install": "install/", "help": "help/"}
LANGS = ("en", "ru")

read = lambda path: Path(path).read_text(encoding="utf-8")
esc = lambda text: html.escape(text, quote=True)


# ---- Words

def say(text, lang):
    return re.sub(r"\[\[(.*?)\|\|(.*?)\]\]", lambda m: m[1 + LANGS.index(lang)], text, flags=re.S)


def many(n, one, few, lots):
    if n % 10 == 1 and n % 100 != 11: return one
    return few if n % 10 in (2, 3, 4) and n % 100 not in (12, 13, 14) else lots


def plain(markup):
    return html.unescape(re.sub(r"\s+", " ", re.sub(r"<[^>]+>", "", markup))).strip()


def slug(text):
    """The id GitHub gives a heading, so that a link to a document works here too."""
    return re.sub(r"[^\w\- ]", "", re.sub(r"[`*]", "", text).strip().lower()).replace(" ", "-")


# ---- Addresses

def path_of(lang, page):
    return ("ru/" if lang == "ru" else "") + PAGES[page]


def root_of(lang, page):
    return "../" * path_of(lang, page).count("/")


def link(lang, here, there):
    return root_of(lang, here) + path_of(lang, there) or "./"


# ---- The documents

HELP = {  # the sections of the README that make the page "Help", in this order
    "en": ["Use", "If something goes wrong", "Known limitations", "Triple screens (experimental)", "RTX 20", "RTX 30 and dlssg_for_sm86", "RTX 40 and MFG-Unlocker", "NVIDIA Smooth Motion (RTX 40 and RTX 50)"],
    "ru": ["Как пользоваться", "Если что-то не так", "Ограничения", "Тройные мониторы (экспериментально)", "RTX 20", "Про dlssg_for_sm86", "RTX 40 и MFG-Unlocker", "NVIDIA Smooth Motion (RTX 40 и RTX 50)"],
}
ELSEWHERE = {"#nvidia-or-amd": "home#cards", "#nvidia-или-amd": "home#cards", "#screenshots": "home#measured", "#скриншоты": "home#measured", "#install": "install#install", "#установка": "install#установка"}


def document_link(target, lang, here):
    """Where a link of a Markdown document leads on the site."""
    file, _, part = target.partition("#")
    part = "#" + part if part else ""
    if "://" in file: return target
    name = file.rsplit("/", 1)[-1]
    if name.startswith("INSTALL") or (not file and here == "install"): return ("" if here == "install" and part else link(lang, here, "install")) + part
    if part in ["#" + slug(h) for h in HELP[lang]]: return ("" if here == "help" else link(lang, here, "help")) + part
    if part in ELSEWHERE:
        page, _, there = ELSEWHERE[part].partition("#"); return link(lang, here, page) + "#" + there
    readme = "" if lang == "en" else "/blob/main/README.ru.md"
    return f"{REPO}{readme}{part}" if not name or name.startswith("README") else f"{REPO}/blob/main/{file}{part}"


def inline(text, lang, here):
    codes = []
    def keep(m): codes.append(f"<code>{esc(m[1])}</code>"); return f"\0{len(codes) - 1}\0"
    text = esc(re.sub(r"`([^`]+)`", keep, text)).replace("&quot;", '"').replace("&#x27;", "'")
    text = re.sub(r"\[([^\]]+)\]\(([^)\s]+)\)", lambda m: f'<a href="{esc(document_link(m[2], lang, here))}">{m[1]}</a>', text)
    text = re.sub(r"\*\*(.+?)\*\*", r"<strong>\1</strong>", text)
    return re.sub(r"\0(\d+)\0", lambda m: codes[int(m[1])], text)


def bullets(lines, say_):
    """A list, with the lists inside it"""
    items = []
    for line in lines:
        if m := re.match(r"(?:\d+\.|-) (.*)", line): items.append([m[1], []])
        else: items[-1][1].append(line)
    def inner(rest):
        if not rest: return ""
        depth = min(len(l) - len(l.lstrip()) for l in rest); rest = [l[depth:] for l in rest]
        return "\n" + bullets(rest, say_) if re.match(r"\d+\. |- ", rest[0]) else " " + say_(" ".join(rest))
    tag = "ul" if lines[0].startswith("-") else "ol"
    return f"<{tag}>\n" + "\n".join(f"<li>{say_(text)}{inner(rest)}</li>" for text, rest in items) + f"\n</{tag}>"


def cells(line):
    return [c.strip() for c in line.strip().strip("|").split("|")]


def markdown(text, lang, here):
    """The part of Markdown that the documents use: headings, lists, tables, code and paragraphs."""
    out, lines, i, say_ = [], text.splitlines(), 0, lambda t: inline(t, lang, here)
    while i < len(lines):
        line = lines[i]
        if not line.strip(): i += 1; continue
        if line.startswith("```"):
            end = next(k for k in range(i + 1, len(lines)) if lines[k].startswith("```"))
            out.append(f"<pre><code>{esc(chr(10).join(lines[i + 1:end]))}</code></pre>"); i = end + 1; continue
        if m := re.match(r"(#{2,4}) (.+)", line):
            n = len(m[1]); out.append(f'<h{n} id="{esc(slug(m[2]))}">{say_(m[2])}</h{n}>'); i += 1; continue
        if line.startswith("|"):
            end = i
            while end < len(lines) and lines[end].startswith("|"): end += 1
            head = "".join(f'<th scope="col">{say_(c)}</th>' for c in cells(line))
            body = "\n".join("<tr>" + "".join(f"<td>{say_(c)}</td>" for c in cells(l)) + "</tr>" for l in lines[i + 2:end])
            out.append(f'<div class="scroll" tabindex="0">\n<table>\n<thead><tr>{head}</tr></thead>\n<tbody>\n{body}\n</tbody>\n</table>\n</div>'); i = end; continue
        if re.match(r"(\d+\.|-) ", line):
            end = i  # the list with everything that is set in below it
            while end < len(lines) and (re.match(r"(\d+\.|-) |\s+\S", lines[end])): end += 1
            out.append(bullets(lines[i:end], say_)); i = end; continue
        end = i
        while end < len(lines) and lines[end].strip() and not re.match(r"```|#{2,4} |\||\d+\. |- ", lines[end]): end += 1
        out.append(f"<p>{say_(' '.join(lines[i:end]))}</p>"); i = end
    return "\n".join(out)


def section(text, title):
    """One section of a document, without the smaller section about diagnostics"""
    lines = text.splitlines()
    at = next(i for i, l in enumerate(lines) if re.fullmatch(r"#{2,3} " + re.escape(title), l))
    depth, out = lines[at].index(" "), ["## " + title]
    for line in lines[at + 1:]:
        if re.match(r"#{1,%d} |### .*(?:diagnostics|диагностика)" % depth, line): break
        if not line.startswith("<a id="): out.append(line)
    return "\n".join(out)


# ---- Parts of the pages

RESULTS = [("GeForce RTX 3080", "2X", 62, 124), ("GeForce RTX 3080", "4X", 41, 160), ("GeForce RTX 2070 SUPER", "2X", 52, 104), ("GeForce RTX 2070 SUPER", "3X", 43, 130),
           ("GeForce RTX 2070 SUPER", "4X", 39, 156), ("RTX 3050 Ti Laptop, 4 GB||RTX 3050 Ti Laptop, 4 ГБ", "2X", 31, 60), ("RTX 3050 Ti Laptop, 4 GB||RTX 3050 Ti Laptop, 4 ГБ", "4X", 23, 89)]
SHOTS = [("fg4x-2", 720, "4X in a tunnel: 40 real frames, 159 on screen||4X в тоннеле: 40 настоящих кадров, 159 на экране"), ("fg4x-3", 720, "4X in the rain at sunset: 40 real frames, 169 on screen||4X в дождь на закате: 40 настоящих кадров, 169 на экране"),
         ("fg2x-1", 719, "2X in the cockpit: 62 real frames, 124 on screen||2X в кокпите: 62 настоящих кадра, 124 на экране"), ("fg2x-4", 719, "2X from the side: 58 real frames, 116 on screen||2X сбоку: 58 настоящих кадров, 116 на экране"),
         ("fg4x-1", 723, "4X after the rain: 41 real frames, 160 on screen||4X после дождя: 41 настоящий кадр, 160 на экране"), ("fg4x-laptop-1", 720, "4X on an RTX 3050 Ti laptop: 23 real frames, 89 on screen||4X на ноутбуке с RTX 3050 Ti: 23 настоящих кадра, 89 на экране")]


def pair(text, lang):
    """One language of "English||Russian" """
    return text.split("||")[LANGS.index(lang)] if "||" in text else text


def buttons(release, lang):
    f = release["file"]; size = f"{f['size'] / 1e6:.1f}".replace(".", "," if lang == "ru" else ".")
    return say(f'<a class="button" href="{REPO}/releases/download/v{release["version"]}/{f["name"]}">[[Download {release["version"]}||Скачать {release["version"]}]]</a> <span class="version">[[zip, {size} MB, Windows 10 and 11||zip, {size} МБ, Windows 10 и 11]]</span>', lang)


def results(lang):
    return "\n".join(f'      <tr><th scope="row">{pair(c, lang)}</th><td>{m}</td><td class="real">{a}</td><td class="shown" style="--a:{a / 1.7:.0f}%;--b:{b / 1.7:.0f}%">{b}</td></tr>' for c, m, a, b in RESULTS)


def shots(lang):
    return "\n".join(f'    <li><a href="%root%screenshots/{n}.jpg"><img src="%root%media/{n}-1280.webp" width="1280" height="{h}" loading="lazy" alt="Assetto Corsa, DLSS-G {esc(pair(t, lang))}"></a><p>{pair(t, lang)}</p></li>' for n, h, t in SHOTS)


def questions(lang):
    """[(question, answer)] of faq.html"""
    return [tuple(pair(part.lstrip("? ") if n == 0 else part.strip(), lang) for n, part in enumerate(block.split("\n", 1)))
            for block in re.split(r"\n\s*\n", read(SITE / "faq.html").strip())]


def fill(text, lang, values):
    text = say(text, lang)
    for _ in range(3):  # a part may hold a name itself
        text = re.sub(r"%([a-z_]+)%", lambda m: str(values[m[1]]) if m[1] in values else m[0], text)
    return text


# ---- Whole pages

KOFI = '<svg viewBox="0 0 24 24" width="28" height="28" aria-hidden="true"><path d="M2 6h15v8.5a4.5 4.5 0 0 1-4.5 4.5h-6A4.5 4.5 0 0 1 2 14.5zM18.5 6.5h.5a4 4 0 0 1 0 8h-.7v-2.3h.7a1.7 1.7 0 0 0 0-3.4h-.5z"/><path class="heart" d="M9.5 15.2 6.3 12a2 2 0 0 1 3.2-2.3A2 2 0 0 1 12.7 12z"/></svg>'
HEART = '<svg viewBox="0 0 24 24" width="20" height="20" aria-hidden="true"><path class="heart" d="M12 21 3.3 12.2a5.4 5.4 0 0 1 8.7-6.3 5.4 5.4 0 0 1 8.7 6.3z"/></svg>'
PATREON = '<svg viewBox="0 0 24 24" width="28" height="28" aria-hidden="true"><path d="M2 3h3.8v18H2z"/><circle cx="15" cy="9.8" r="6.8"/></svg>'


def frame(lang, page, title, description, body, data, extra=""):
    root, other = root_of(lang, page), "ru" if lang == "en" else "en"
    url = lambda l: BASE + path_of(l, page)
    style, script = (hashlib.sha256(read(SITE / f).encode()).hexdigest()[:8] for f in ("site.css", "site.js"))
    home = link(lang, page, "home")
    alternates = "\n".join(f'<link rel="alternate" hreflang="{h}" href="{url(l)}">' for h, l in (("en", "en"), ("ru", "ru"), ("x-default", "en")))
    current = lambda p: ' aria-current="page"' if p == page else ""
    here = lambda p: '<i class="here"></i>' if p == page else ""
    google = "\n".join(f'<meta name="google-site-verification" content="{g}">' for g in GOOGLE)
    return say(f"""<!DOCTYPE html>
<html lang="{lang}">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>{esc(title)}</title>
<meta name="description" content="{esc(description)}">
{google}
<link rel="canonical" href="{url(lang)}">
{alternates}
<meta name="theme-color" content="#0b0a0c">
<meta property="og:type" content="website">
<meta property="og:site_name" content="ac-dlssg">
<meta property="og:locale" content="[[en_US||ru_RU]]">
<meta property="og:url" content="{url(lang)}">
<meta property="og:title" content="{esc(title)}">
<meta property="og:description" content="{esc(description)}">
<meta property="og:image" content="{BASE}logo/social-preview.png">
<meta property="og:image:width" content="1280">
<meta property="og:image:height" content="640">
<meta name="twitter:card" content="summary_large_image">
<link rel="icon" type="image/svg+xml" href="{root}logo/ac-dlssg-mark.svg">
<link rel="icon" type="image/png" sizes="96x96" href="{root}logo/icon-96.png">
<link rel="icon" sizes="16x16 32x32 48x48" href="{root}favicon.ico">
<link rel="apple-touch-icon" href="{root}logo/icon-180.png">
<style>@media (prefers-reduced-motion: no-preference) {{ @view-transition {{ navigation: auto; }} }}</style>
<link rel="stylesheet" href="{root}site.css?v={style}">
<script src="{root}site.js?v={script}" defer></script>
{extra}<script type="speculationrules">{{"prefetch":[{{"where":{{"href_matches":"{urlsplit(BASE).path}*"}},"eagerness":"moderate"}}]}}</script>
<script type="application/ld+json">
{json.dumps({"@context": "https://schema.org", "@graph": data}, ensure_ascii=False, indent=1).replace("</", "<" + chr(92) + "/")}
</script>
</head>
<body>
<a class="skip" href="#top">[[To the content||К содержанию]]</a>
<header class="bar">
  <a class="brand" href="{home}"><img src="{root}logo/ac-dlssg-mark.svg" width="32" height="32" alt="">ac-dlssg</a>
  <nav aria-label="[[Pages||Страницы]]">
    <a href="{link(lang, page, "install")}"{current("install")}>[[Install||Установка]]{here("install")}</a>
    <a href="{link(lang, page, "help")}"{current("help")}>[[Help||Справка]]{here("help")}</a>
    <a href="{home if page != "home" else ""}#questions">[[Questions||Вопросы]]</a>
    <a href="{REPO}">GitHub</a>
  </nav>
  <a class="support" href="#thanks">{HEART}<span>[[Support||Поддержать]]</span></a>
  <a class="language" href="{root + path_of(other, page) or "./"}" hreflang="{other}" lang="{other}">{"Русский" if other == "ru" else "English"}</a>
  <a class="get" href="{home if page != "home" else ""}#download">[[Download||Скачать]]</a>
<i class="read" aria-hidden="true"></i></header>
""", lang) + body + say(f"""
<footer class="foot">
  <section class="thanks" id="thanks">
    <div class="wide">
      <h2>[[Say thank you||Сказать спасибо]]</h2>
      <p>[[ac-dlssg is free, and every feature stays free. If you like it, you can buy its author a coffee on <span class="whole">Ko-fi</span> or join on Patreon. It is optional, and money unlocks nothing extra.||ac-dlssg бесплатный, и все функции останутся бесплатными. Если мод вам по душе, можно угостить автора кофе на <span class="whole">Ko-fi</span> или подписаться на Patreon. Это по желанию: за деньги ничего дополнительно не открывается.]]</p>
      <p class="buttons"><a class="give kofi" href="https://ko-fi.com/flopsy2iq">{KOFI}<span>[[Buy a coffee on Ko-fi||Угостить кофе на Ko-fi]]</span></a> <a class="give patreon" href="https://www.patreon.com/c/flopsy2iq">{PATREON}<span>[[Join on Patreon||Подписаться на Patreon]]</span></a></p>
    </div>
  </section>
  <div class="wide">
    <ul>
      <li><a href="{home}">ac-dlssg</a></li>
      <li><a href="{link(lang, page, "install")}">[[How to install||Как установить]]</a></li>
      <li><a href="{link(lang, page, "help")}">[[Help||Справка]]</a></li>
      <li><a href="{REPO}/releases">[[All versions||Все версии]]</a></li>
      <li><a href="{REPO}">[[Source code||Исходный код]]</a></li>
      <li><a href="https://www.nexusmods.com/assettocorsa/mods/124">Nexus Mods</a></li>
      <li><a href="https://www.overtake.gg/downloads/ac-dlssg-dlss-frame-generation-for-assetto-corsa-csp.87821/">OverTake</a></li>
      <li><a href="https://sotf-complete.flopsy2iq.love/{"ru/" if lang == "ru" else ""}">[[For Sons Of The Forest: SOTF Complete||Для Sons Of The Forest: SOTF Complete]]</a></li>
    </ul>
    <p>[[An unofficial project, not affiliated with or endorsed by Kunos Simulazioni, NVIDIA or the makers of Custom Shaders Patch. Assetto Corsa, NVIDIA, GeForce RTX and DLSS are trademarks of their owners. ac-dlssg contains no files of NVIDIA: the installer downloads them from NVIDIA's own release.||Неофициальный проект: он не связан с Kunos Simulazioni, NVIDIA и авторами Custom Shaders Patch и не одобрен ими. Assetto Corsa, NVIDIA, GeForce RTX и DLSS являются товарными знаками своих владельцев. В ac-dlssg нет файлов NVIDIA: установщик скачивает их из выпуска самой NVIDIA.]]</p>
  </div>
</footer>
</body>
</html>
""", lang)


def crumbs(lang, page, name):
    return {"@type": "BreadcrumbList", "itemListElement": [
        {"@type": "ListItem", "position": 1, "name": "ac-dlssg", "item": BASE + path_of(lang, "home")},
        {"@type": "ListItem", "position": 2, "name": name, "item": BASE + path_of(lang, page)}]}


def software(lang, release, description):
    return {"@type": "SoftwareApplication", "@id": BASE + "#mod", "name": "ac-dlssg", "alternateName": ["AC DLSSG", "AC DLSS-G", "Assetto Corsa DLSS Frame Generation"], "description": description, "url": BASE + path_of(lang, "home"),
            "applicationCategory": "GameApplication", "applicationSubCategory": pair("Game mod||Мод для игры", lang), "operatingSystem": "Windows 10, Windows 11", "softwareVersion": release["version"], "datePublished": "2026-09-29", "dateModified": release["published"],
            "downloadUrl": f"{REPO}/releases/download/v{release['version']}/{release['file']['name']}", "fileSize": f"{release['file']['size'] / 1e6:.1f} MB", "softwareRequirements": "Assetto Corsa, Custom Shaders Patch 0.3.0-preview, NVIDIA GeForce RTX",
            "releaseNotes": f"{REPO}/releases/tag/v{release['version']}", "license": "https://www.gnu.org/licenses/gpl-3.0.html", "isAccessibleForFree": True, "offers": {"@type": "Offer", "price": "0", "priceCurrency": "USD"},
            "image": BASE + "logo/social-preview.png", "screenshot": [f"{BASE}screenshots/{n}.jpg" for n, _, _ in SHOTS], "author": {"@type": "Person", "name": "flopsy2iq", "url": "https://flopsy2iq.love", "sameAs": ["https://github.com/flopsy2iqq"]},
            "sameAs": [REPO, "https://www.nexusmods.com/assettocorsa/mods/124", "https://www.overtake.gg/downloads/ac-dlssg-dlss-frame-generation-for-assetto-corsa-csp.87821/"],
            "about": {"@type": "VideoGame", "name": "Assetto Corsa", "url": "https://store.steampowered.com/app/244210/Assetto_Corsa/"}}


def document(lang, heading, lead, text, here, extra=""):
    contents = "\n".join(f'<li><a href="#{esc(slug(h))}">{esc(re.sub("[`*]", "", h))}</a></li>' for h in re.findall(r"^## (.+)$", text, flags=re.M))
    return say(f"""<main id="top" class="doc">
<header class="wide">
<h1>{heading}</h1>
<div class="lead">{lead}</div>{extra}
</header>
<div class="wide columns">
<nav class="contents" aria-label="[[On this page||На этой странице]]"><ul>
{contents}
</ul></nav>
<div class="text guide">
""", lang) + markdown(text, lang, here) + "\n</div>\n</div>\n</main>"


# How to report a weakness (RFC 9116). Renew the date once a year: --check complains a month before.
EXPIRES = "2027-12-01T00:00:00Z"
SECURITY_TXT = f"""Contact: {REPO}/security/advisories/new
Expires: {EXPIRES}
Preferred-Languages: en, ru
Canonical: {BASE}.well-known/security.txt
"""


def style_hashes(out):
    blocks = {b for name, text in out.items() if name.endswith(".html") for b in re.findall(r"<style>(.*?)</style>", text, re.S)}
    return sorted("'sha256-" + base64.b64encode(hashlib.sha256(b.encode()).digest()).decode() + "'" for b in blocks)


def headers(out):
    """What Cloudflare sends with every answer, after the OWASP Secure Headers Project. The pages load
    nothing from elsewhere; the one exception is the YouTube player, after a click."""
    policy = "; ".join(("default-src 'none'", "script-src 'self' 'inline-speculation-rules'", "style-src 'self' 'unsafe-inline'",
                        "style-src-elem 'self' " + " ".join(style_hashes(out)), "style-src-attr 'unsafe-inline'", "img-src 'self'", "media-src 'self'",
                        "font-src 'self'", "connect-src 'self'", "manifest-src 'self'", "frame-src https://www.youtube-nocookie.com", "object-src 'none'",
                        "base-uri 'self'", "form-action 'none'", "frame-ancestors 'none'", "upgrade-insecure-requests"))
    return f"""/*
  Content-Security-Policy: {policy}
  Strict-Transport-Security: max-age=31536000
  X-Content-Type-Options: nosniff
  X-Frame-Options: DENY
  Referrer-Policy: strict-origin-when-cross-origin
  Permissions-Policy: camera=(), microphone=(), geolocation=(), payment=(), usb=()
  Cross-Origin-Opener-Policy: same-origin
  ! Access-Control-Allow-Origin

https://:project.pages.dev/*
  X-Robots-Tag: noindex

https://:version.:project.pages.dev/*
  X-Robots-Tag: noindex
"""


def build():
    release, out = json.loads(read(SITE / "release.json")), {}
    out["site.css"], out["site.js"] = read(SITE / "site.css"), read(SITE / "site.js")
    out[f"{INDEXNOW}.txt"] = INDEXNOW
    out["robots.txt"] = f"User-agent: *\nAllow: /\n\nSitemap: {BASE}sitemap.xml\n"
    out[".well-known/security.txt"] = SECURITY_TXT
    out["CNAME"] = BASE.split("/")[2] + "\n"  # GitHub Pages sends the old address on to this one
    for lang in LANGS:
        values = dict(release, repo=REPO, root=root_of(lang, "home"), install=link(lang, "home", "install"), help=link(lang, "home", "help"), results=results(lang), shots=shots(lang), buttons=buttons(release, lang))
        asked = questions(lang)
        values["faq"] = "\n".join(f"  <details><summary>{q}</summary><p>{a}</p></details>" for q, a in asked)
        title = pair("ac-dlssg: DLSS Frame Generation mod for Assetto Corsa||ac-dlssg: генерация кадров DLSS для Assetto Corsa", lang)
        text = pair("Free mod that adds NVIDIA DLSS Frame Generation 2X, 3X and 4X to Assetto Corsa with CSP, on RTX 20, 30, 40 and 50. In our test 41 fps became 160.||"
                    "Бесплатный мод: NVIDIA DLSS Frame Generation 2X, 3X и 4X в Assetto Corsa с CSP, на RTX 20, 30, 40 и 50. В нашем тесте 41 кадр превратился в 160.", lang)
        data = [software(lang, release, text), {"@type": "WebSite", "name": "ac-dlssg", "alternateName": ["AC DLSSG", "AC DLSS-G"], "url": BASE + path_of(lang, "home"), "inLanguage": lang},
                {"@type": "FAQPage", "inLanguage": lang, "mainEntity": [{"@type": "Question", "name": q, "acceptedAnswer": {"@type": "Answer", "text": plain(a)}} for q, a in asked]}]
        out[path_of(lang, "home") + "index.html"] = frame(lang, "home", title, text, fill(read(SITE / "home.html"), lang, values), data)

        guide = read(DOCS / ("INSTALL.md" if lang == "en" else "INSTALL.ru.md")); guide = guide[guide.index("\n", guide.index("\n# ") + 1):]
        guide = re.sub(r"\n## [^\n]+\n(?:(?!\n## ).)*ko-fi\.com.*", "\n", guide, flags=re.S)  # GitHub needs its own thanks, here every page ends with them
        intro, rest = guide.split("\n## ", 1)
        title = pair("How to install ac-dlssg: frame generation in Assetto Corsa||Как установить ac-dlssg: генерация кадров в Assetto Corsa", lang)
        text = pair("Install DLSS Frame Generation in Assetto Corsa step by step: CSP preview, DLSS on, MSAA off, install.bat. How to check it, update it and remove it.||"
                    "Генерация кадров DLSS в Assetto Corsa по шагам: CSP preview, DLSS включён, MSAA выключен, install.bat. Как проверить, обновить и удалить мод.", lang)
        name = pair("How to install ac-dlssg||Как установить ac-dlssg", lang)
        out[path_of(lang, "install") + "index.html"] = frame(lang, "install", title, text, document(lang, name, markdown(intro, lang, "install"), "## " + rest, "install", f'\n<p class="buttons">{buttons(release, lang)}</p>'), [crumbs(lang, "install", name)])

        readme = read(SITE.parent / ("README.md" if lang == "en" else "README.ru.md"))
        title = pair("ac-dlssg help: frame generation off, ghosting, triple screens||ac-dlssg, справка: нет генерации, шлейфы, тройные мониторы", lang)
        text = pair("DLSS Frame Generation does not start in Assetto Corsa? What the messages mean, ghosting, stutter, Smooth Motion, triple screens, RTX 20, 30 and 40.||"
                    "Генерация кадров DLSS не включается в Assetto Corsa? Что значат сообщения, шлейфы, рывки, Smooth Motion, тройные мониторы, RTX 20, 30 и 40.", lang)
        name = pair("Help||Справка", lang)
        lead = say("<p>[[What the messages of the mod mean, what to do about them, and what is special about each generation of cards.||Что значат сообщения мода, что с ними делать и чем отличается каждое поколение карт.]]</p>", lang)
        out[path_of(lang, "help") + "index.html"] = frame(lang, "help", title, text, document(lang, name, lead, "\n\n".join(section(readme, h) for h in HELP[lang]), "help"), [crumbs(lang, "help", name)])

    lost = frame("en", "home", "Page not found: ac-dlssg", "This page of ac-dlssg does not exist.", '<main id="top" class="doc"><header class="wide"><h1>There is no such page</h1>'
                 '<p class="lead">The address may be old. Go to <a href="./">the first page</a>, <a href="install/">how to install</a> or <a href="help/">help</a>.</p>'
                 '<p class="lead" lang="ru">Такой страницы нет. Вот <a href="ru/">главная</a>, <a href="ru/install/">установка</a> и <a href="ru/help/">справка</a>.</p></header></main>', [])
    lost = re.sub(r'<link rel="(?:canonical|alternate)"[^>]*>\n|<meta property="og:[^>]*>\n|<script type="application/ld\+json">.*?</script>\n', "", lost, flags=re.S)
    out["404.html"] = lost.replace('<meta charset="utf-8">', '<meta charset="utf-8">\n<base href="/">\n<meta name="robots" content="noindex">').replace('href="#', 'href="./#')
    urls = []
    for page in PAGES:
        for lang in LANGS:
            alternates = "".join(f'\n    <xhtml:link rel="alternate" hreflang="{h}" href="{BASE + path_of(l, page)}"/>' for h, l in (("en", "en"), ("ru", "ru"), ("x-default", "en")))
            images = "".join(f"\n    <image:image><image:loc>{BASE}screenshots/{n}.jpg</image:loc></image:image>" for n, _, _ in SHOTS) if page == "home" else ""
            urls.append(f"  <url>\n    <loc>{BASE + path_of(lang, page)}</loc>\n    <lastmod>{release['updated']}</lastmod>{alternates}{images}\n  </url>")
    out["sitemap.xml"] = ('<?xml version="1.0" encoding="UTF-8"?>\n<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9" xmlns:xhtml="http://www.w3.org/1999/xhtml" '
                          'xmlns:image="http://www.google.com/schemas/sitemap-image/1.1">\n' + "\n".join(urls) + "\n</urlset>\n")
    out["_headers"] = headers(out)
    return out


# ---- Looking the pages over

class Page(HTMLParser):
    def __init__(self, text):
        super().__init__(); self.ids, self.links, self.wrong, self.h1, self.meta, self.alternates, self.data, self.title, self.base, self._in = set(), [], [], 0, {}, {}, [], "", "", None
        self.feed(text)

    def handle_starttag(self, tag, attrs):
        a = dict(attrs); self._in = "data" if a.get("type") == "application/ld+json" else tag
        if "id" in a:
            if a["id"] in self.ids: self.wrong.append(f"id {a['id']} twice")
            self.ids.add(a["id"])
        if tag == "h1": self.h1 += 1
        if tag == "base": self.base = a["href"]
        if tag == "img" and "alt" not in a: self.wrong.append(f"no alt: {a.get('src')}")
        if tag == "meta" and "name" in a: self.meta[a["name"]] = a["content"]
        if tag == "link" and "hreflang" in a: self.alternates[a["hreflang"]] = a["href"]
        if tag == "link" and a.get("rel") == "canonical": self.meta["canonical"] = a["href"]
        for key in ("href", "src", "poster", "data-src"):
            if a.get(key) is not None: self.links.append(a[key])
        for key in ("srcset", "imagesrcset"):
            if key in a: self.links += [s.split()[0] for s in a[key].split(",")]

    def handle_data(self, text):
        if self._in == "title": self.title += text
        if self._in == "data": self.data.append(text)

    def handle_endtag(self, tag): self._in = None


def look_over(out):
    wrong, pages = [], {name: Page(text) for name, text in out.items() if name.endswith(".html")}
    # What the security headers would block, and the date in security.txt
    for name, text in out.items():
        if name.endswith(".html"):
            if re.search(r"<[a-z][^>]*\son[a-z]+=", text): wrong.append(f"{name}: a script in an attribute")
            for attrs, body in re.findall(r"<script([^>]*)>(.*?)</script>", text, re.S):
                if body.strip() and not re.search(r'type="(?:application/ld\+json|speculationrules)"', attrs): wrong.append(f"{name}: a script inside of the page")
            wrong += [f"{name}: loads {u}" for u in re.findall(r'<(?:script|img|source|video|audio|iframe|link rel="stylesheet")[^>]*\s(?:src|href)="(https?:[^"]+)"', text)]
    left = (datetime.datetime.fromisoformat(EXPIRES.replace("Z", "+00:00")) - datetime.datetime.now(datetime.timezone.utc)).days
    if not 30 < left <= 366: wrong.append(f"security.txt: {left} days until it expires, it must be between 30 and 366")
    address = lambda name: BASE + ("" if name == "404.html" else name[:-len("index.html")])
    by_address = {address(n): p for n, p in pages.items() if n != "404.html"}
    for name, page in pages.items():
        say_ = lambda what: wrong.append(f"{name}: {what}")
        for w in page.wrong: say_(w)
        if page.h1 != 1: say_(f"{page.h1} headings of the first level")
        if left := re.search(r"\[\[|\]\]|\|\||%[a-z_:]+%|<version>|<версия>", out[name]): say_(f"left over: {left[0]}")
        for text in page.data: json.loads(text)
        if name != "404.html":
            if not 30 <= len(page.title) <= 66: say_(f"title of {len(page.title)} letters")
            if not 110 <= len(page.meta["description"]) <= 160: say_(f"description of {len(page.meta['description'])} letters")
            if page.meta["canonical"] != address(name): say_("canonical address")
            for lang, there in page.alternates.items():
                if there not in by_address or by_address[there].alternates != page.alternates: say_(f"hreflang {lang}")
        for target in page.links:
            url = urljoin(urljoin(address(name), page.base), target)
            if not url.startswith(BASE): continue
            parts = urlsplit(url); file = unquote(parts.path)[len(urlsplit(BASE).path):]
            file = file + "index.html" if not file or file.endswith("/") else file
            if file not in out and not (DOCS / file).is_file(): say_(f"leads nowhere: {target}")
            elif parts.fragment and file in pages and unquote(parts.fragment) not in pages[file].ids: say_(f"no such place: {target}")
    return wrong


def ask_github():
    r = json.loads(subprocess.run(["gh", "release", "list", "--repo", REPO.split("github.com/")[1], "--limit", "1", "--json", "tagName"], capture_output=True, check=True, encoding="utf-8").stdout)[0]
    r = json.loads(subprocess.run(["gh", "release", "view", r["tagName"], "--repo", REPO.split("github.com/")[1], "--json", "tagName,publishedAt,assets"], capture_output=True, check=True, encoding="utf-8").stdout)
    pick = lambda end: next({"name": a["name"], "size": a["size"]} for a in r["assets"] if a["name"].endswith(end))
    day = r["publishedAt"][:10]
    data = {"version": r["tagName"].lstrip("v"), "published": day, "updated": day, "file": pick(".zip")}
    (SITE / "release.json").write_text(json.dumps(data, indent=2) + "\n", encoding="utf-8", newline="\r\n")


def main():
    p = argparse.ArgumentParser(); p.add_argument("--check", action="store_true"); p.add_argument("--release", action="store_true"); o = p.parse_args()
    if o.release: ask_github()
    out = build(); wrong = look_over(out)
    for name, text in out.items():
        file = DOCS / name
        if o.check:
            if not file.is_file() or read(file) != text: wrong.append(f"{name}: not up to date, run python site/build.py")
        else:
            file.parent.mkdir(parents=True, exist_ok=True); file.write_text(text, encoding="utf-8", newline="\r\n")
    for w in wrong: print("WRONG", w)
    print(f"{len(out)} files, {len(wrong)} wrong"); sys.exit(bool(wrong))


if __name__ == "__main__": main()
