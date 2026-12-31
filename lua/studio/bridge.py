"""Jupyter kernels and notebook files for the Neovim studio, as JSON lines."""
import base64, contextlib, hashlib, html, json, os, re, sys, time

CACHE = os.path.expanduser("~/.cache/nvim/studio")
IMAGES = {"image/png": "png", "image/jpeg": "jpg", "image/svg+xml": "svg"}

PYTHON = r'''
import sys, types
def _load():
    m = types.ModuleType("_studio")
    exec(SOURCE, m.__dict__)
    sys.modules["_studio"] = m
    m.setup(PATH, NIGHT)
_load()
del _load, sys, types
'''
PYTHON_SOURCE = r'''
import json, reprlib, sys, types
short = reprlib.Repr()
short.maxstring = short.maxother = 80

def fresh(*_):
    """Single lines keep their figure open. A whole cell starts without it."""
    b = sys.modules.get("matplotlib_inline.backend_inline")
    if b and get_ipython().kernel.get_parent().get("metadata", {}).get("studio_keep") is False:
        b.Gcf.destroy_all()

def figures(*_):
    """Tag each figure, and redraw the ones a single line changed."""
    b = sys.modules.get("matplotlib_inline.backend_inline")
    if not b:
        return
    if not hasattr(b, "_studio"):
        b._studio = b._fetch_figure_metadata
        b._fetch_figure_metadata = lambda fig: {**(b._studio(fig) or {}), "studio_figure": id(fig)}
    keep = bool(get_ipython().kernel.get_parent().get("metadata", {}).get("studio_keep"))
    b.InlineBackend.instance().close_figures = not keep
    if keep:
        for manager in b.Gcf.get_all_fig_managers():
            fig = manager.canvas.figure
            if fig.stale and fig not in b.show._to_draw:
                b.show._to_draw.append(fig)
                b.show._draw_called = True

PARTS = ("_color", "_facecolor", "_edgecolor", "_hatch_color", "_gapcolor", "_markerfacecolor", "_markerfacecoloralt", "_markeredgecolor",
    "_facecolors", "_edgecolors", "_facecolor3d", "_edgecolor3d")

def night(draw, fig, paper, ink):
    """The figure again for a dark page. Blacks, whites and grays trade places, and data colors stay."""
    import numpy as np
    from matplotlib.colors import is_color_like, to_rgba, to_rgba_array
    if min(to_rgba(fig.get_facecolor())[:3]) < 0.8:
        return None
    paper, ink = np.array(to_rgba(paper))[:3], np.array(to_rgba(ink))[:3]

    def swap(value):
        if value is None or isinstance(value, str) and (value == "none" or not is_color_like(value)):
            return value
        rgba = to_rgba_array(value).copy()
        for c in rgba:
            if c[:3].max() - c[:3].min() < 0.1:
                c[:3] = ink + (paper - ink) * c[:3]
            else:
                c[:3] += (1 - c[:3]) * max(0, 0.25 - c[:3] @ (0.2126, 0.7152, 0.0722))
        return rgba if getattr(value, "ndim", 1) == 2 else tuple(rgba[0])

    # Laying it out again could move things in the figure itself.
    artists, changed = fig.findobj(), [(fig, "_layout_engine", fig.__dict__["_layout_engine"])]
    fig.__dict__["_layout_engine"] = None
    for a in list(artists):
        artists += [getattr(a, name) for name in ("_bbox_patch", "arrow_patch", "pane", "gridlines") if getattr(a, name, None) is not None]
    try:
        for a in artists:
            for name in PARTS if getattr(a, "_A", None) is None else ():
                if name in a.__dict__:
                    changed.append((a, name, a.__dict__[name]))
                    a.__dict__[name] = swap(a.__dict__[name])
        return draw()[0]
    finally:
        for a, name, value in reversed(changed):
            a.__dict__[name] = value

def setup(path, colors):
    from IPython.core import pylabtools
    ip, retina = get_ipython(), pylabtools.retina_figure
    def both(fig, **options):
        drawn = retina(fig, **options)
        return drawn and (drawn[0], {**drawn[1], "studio_night": night(lambda: retina(fig, **options), fig, *colors)})
    if colors:
        pylabtools.retina_figure = both
    globals()["get_ipython"] = lambda: ip
    ip.events.register("pre_run_cell", fresh)
    ip.events.register("post_execute", figures)
    ip.run_line_magic("config", "InlineBackend.figure_formats = ['retina']")
    if path and path not in sys.path:
        sys.path.insert(0, path)

def size(v):
    shape = getattr(v, "shape", None)
    if isinstance(shape, tuple):
        return " × ".join(map(str, shape))
    return str(len(v)) if isinstance(v, (str, bytes, list, tuple, dict, set, frozenset)) else ""

def preview(v):
    if hasattr(v, "columns") and hasattr(v, "dtypes"):
        return ", ".join(map(str, list(v.columns)[:12]))
    if type(v).__module__ == "numpy" and hasattr(v, "ravel"):
        return f"{v.dtype}  " + " ".join(f"{x:.4g}" if v.dtype.kind == "f" else str(x) for x in v.ravel()[:8])
    return " ".join(short.repr(v).split())[:160]

import inspect, re

FRAMES = {
    "pandas": {"groupby": {"by": 0}, "sort_values": {"by": 0}, "drop": {"labels": 0, "columns": None}, "set_index": {"keys": 0},
        "merge": {"on": None, "left_on": None, "right_on": None}, "drop_duplicates": {"subset": 0}, "duplicated": {"subset": 0},
        "pivot": {"index": None, "columns": None, "values": None}, "pivot_table": {"values": 0, "index": None, "columns": None},
        "melt": {"id_vars": 0, "value_vars": 1}, "nlargest": {"columns": 1}, "nsmallest": {"columns": 1}, "explode": {"column": 0},
        "value_counts": {"subset": 0}, "get": {"key": 0}, "pop": {"item": 0}, "join": {"on": None}, "resample": {"on": None}, "filter": {"items": None}},
    "polars": {"select": {"exprs": -1}, "group_by": {"by": -1}, "sort": {"by": 0}, "drop": {"columns": -1}, "join": {"on": None, "left_on": None, "right_on": None},
        "unique": {"subset": 0}, "explode": {"columns": 0}, "unpivot": {"on": 0, "index": None}, "melt": {"id_vars": 0, "value_vars": 1},
        "pivot": {"on": 0, "index": None, "values": None}, "partition_by": {"by": -1}, "get_column": {"name": 0}, "with_columns": {"exprs": -1}, "filter": {"predicates": -1}},
}

def resolve(path):
    names = path.split(".")
    value = get_ipython().user_ns.get(names[0])
    for name in names[1:]:
        if isinstance(inspect.getattr_static(type(value), name, None), property) and not frame(value):
            return None
        value = getattr(value, name, None)
    return value

def frame(v):
    module = type(v).__module__.split(".")[0]
    return module if type(v).__name__ in ("DataFrame", "LazyFrame") and module in ("pandas", "polars") else None

def columns(v):
    return v.collect_schema().names() if hasattr(v, "collect_schema") else list(v.columns)

def scan(text):
    calls, quote, i = [], None, 0
    while i < len(text):
        c = text[i]
        if quote:
            if c == "\\":
                i += 1
            elif c == quote[0]:
                quote = None
        elif c in "\"'":
            quote = (c, i)
        elif c in "([{":
            calls.append([c, i, 0])
        elif c in ")]}" and calls:
            calls.pop()
        elif c == "," and calls:
            calls[-1][2] += 1
        i += 1
    return calls, quote

def kind(v):
    return 9 if inspect.ismodule(v) else 7 if inspect.isclass(v) else 2 if inspect.ismethod(v) else 3 if callable(v) else 6

def named(label, value, detail=None, parens=True):
    item = {"label": label, "kind": kind(value), "sortText": "a" + label, "detail": detail or type(value).__name__}
    if parens and inspect.isroutine(value):
        item.update(insertText=label + "($0)", snippet=True)
    return item

def suggest(before, after):
    line = before.lstrip()
    if line[:1] in ("#", "!"):
        return []
    calls, quote = scan(before)
    space, found = get_ipython().user_ns, []
    if quote:
        mark, at = quote
        typed, outside = before[at + 1:], before[:at]
        end = "" if after.lstrip().startswith(mark) else mark
        key = re.search(r"([A-Za-z_][\w.]*)\s*\[(\s*\[(?:[^\]]*,)?)?\s*$", outside)
        if key:
            v = resolve(key[1])
            keys = columns(v) if frame(v) else list(v.index) if type(v).__name__ == "Series" and hasattr(v, "index") else list(v) if isinstance(v, dict) and not key[2] else []
            return [{"label": k + end, "kind": 5, "sortText": "a" + k, "insertText": k + end} for k in keys if isinstance(k, str) and k.startswith(typed)]
        call = next((c for c in reversed(calls) if c[0] == "("), None)
        target = call and re.search(r"([A-Za-z_][\w.]*)\.(\w+)\s*$", before[:call[1]])
        if target:
            v = resolve(target[1])
            allowed = FRAMES.get(frame(v), {}).get(target[2], {})
            word = re.search(r"(\w+)\s*=\s*\[?[^=]*$", outside[call[1]:])
            if (word[1] in allowed) if word else any(p in (call[2], -1) for p in allowed.values()):
                return [{"label": str(k), "kind": 5, "sortText": "0" + str(k), "detail": "column", "insertText": str(k) + end} for k in columns(v) if str(k).startswith(typed)]
        return []
    number = re.search(r"([A-Za-z_][\w.]*)\[\s*(\d*)$", before)
    if number and number[2]:
        v = resolve(number[1])
        keys = v if isinstance(v, dict) else columns(v) if frame(v) else []
        return [{"label": str(k), "kind": 5, "sortText": f"a{k}"} for k in keys if type(k) is int and str(k).startswith(number[2])]
    parens = not re.match(r"\s*(import|from|(async\s+)?def|class)\s", before) and not after.lstrip().startswith("(")
    attribute = re.search(r"([A-Za-z_][\w.]*)\.(\w*)$", before)
    if attribute:
        v = resolve(attribute[1])
        if v is None:
            return []
        if frame(v):
            found += [{"label": str(k), "kind": 5, "sortText": "0" + str(k), "detail": "column"} for k in columns(v) if str(k).isidentifier()]
        listed = {item["label"] for item in found}
        for name in dir(v):
            if name in listed or name.startswith("_") and not attribute[2].startswith("_"):
                continue
            static = inspect.getattr_static(type(v), name, None)
            if isinstance(static, property):
                found.append({"label": name, "kind": 10, "sortText": "a" + name, "detail": "property"})
            else:
                # Some attributes, like mT on a 1-D array, fail when read.
                try:
                    found.append(named(name, getattr(v, name, None), parens=parens))
                except Exception:
                    found.append({"label": name, "kind": 10, "sortText": "a" + name})
        return found
    if re.search(r"(^|[^\w.])\.\w*$", before) or re.search(r"[)\]]\.\w*$", before):
        return []
    if calls and calls[-1][0] == "(":
        start = calls[-1][1]
        target, inside = re.search(r"([A-Za-z_][\w.]*)\s*$", before[:start]), before[start + 1:]
        f = target and resolve(target[1])
        if callable(f) and not re.search(r"\w\s*=\s*[^,=]*$", inside):
            given = set(re.findall(r"(\w+)\s*=(?!=)", inside))
            try:
                parameters = inspect.signature(f).parameters.values()
            except (ValueError, TypeError):
                parameters = []
            found += [{"label": p.name + "=", "kind": 6, "sortText": f"0{i:03d}_{p.name}", "detail": "parameter"}
                for i, p in enumerate(parameters) if p.kind not in (p.VAR_POSITIONAL, p.VAR_KEYWORD) and p.name not in given]
    typed = re.search(r"\w*$", before)[0]
    stored = re.match(r"\w*\s*(?:[-+*/%&|^@:]|//|\*\*|<<|>>)?=(?!=)", after) or re.search(r"(?:^|\s)(?:del|global|nonlocal|for|as|lambda)\s+\w*$", before)
    hidden = get_ipython().user_ns_hidden
    if not re.match(r"\s*(import|from)\s", before):
        found += [named(k, v, parens=parens and not stored) for k, v in list(space.items()) if (typed.startswith("_") or not k.startswith("_")) and k not in hidden]
    return found

def variables():
    ip, found = get_ipython(), []
    for k, v in list(ip.user_ns.items()):
        if k.startswith("_") or k in ip.user_ns_hidden or isinstance(v, (types.ModuleType, types.FunctionType, type)):
            continue
        found.append({"name": k, "type": type(v).__name__, "size": size(v), "value": preview(v)})
    print(json.dumps(found))

def view(name):
    v = get_ipython().user_ns[name]
    if hasattr(v, "to_string"):
        print(v.head(200).to_string())
    else:
        import pprint
        text = str(v) if hasattr(v, "shape") else pprint.pformat(v, width=110)
        print(text[:200000])
'''
R = r'''
local({
  e <- new.env()
  e$.studio_draw <- function() { p <- getOption("studio.plot"); if (!is.null(p)) grDevices::replayPlot(p); invisible() }
  e$.studio_keep <- function() {
    if (grDevices::dev.cur() > 1) { p <- grDevices::recordPlot(); if (length(p[[1]])) options(studio.plot = p) }
    invisible()
  }
  e$.studio_vars <- function() {
    found <- lapply(ls(globalenv()), function(n) {
      v <- get(n, globalenv())
      if (is.function(v)) return(NULL)
      d <- dim(v)
      s <- if (is.data.frame(v)) paste(utils::head(names(v), 12), collapse = ", ")
        else sub("^ *", "", utils::capture.output(utils::str(v, max.level = 0, give.attr = FALSE))[1])
      list(name = n, type = class(v)[1], size = paste(if (is.null(d)) length(v) else d, collapse = " × "), value = substr(s, 1, 160))
    })
    cat(jsonlite::toJSON(Filter(Negate(is.null), found), auto_unbox = TRUE))
  }
  e$.studio_view <- function(n) {
    v <- get(n, globalenv())
    if (is.data.frame(v)) print(utils::head(as.data.frame(v), 200)) else print(v)
  }
  attach(e, name = "studio", warn.conflicts = FALSE)
  options(repr.plot.width = 7, repr.plot.height = 5, repr.plot.res = 200, jupyter.plot_mimetypes = "image/png")
})
'''


def emit(**event):
    # Neovim may be gone already. The kernel still has to be shut down.
    with contextlib.suppress(BrokenPipeError):
        sys.stdout.write(json.dumps(event) + "\n")
        sys.stdout.flush()


def text(value):
    return "".join(value) if isinstance(value, list) else value


def recolor(source, target, paper, ink):
    """The same swap for a finished picture. Only for lines and points on white, since a photo or heat map would lose its colors."""
    import numpy as np
    from PIL import Image
    image = Image.open(source).convert("RGBA")
    rgb = np.asarray(Image.alpha_composite(Image.new("RGBA", image.size, "white"), image).convert("RGB"), dtype=np.float32) / 255
    white, top = rgb.min(2, keepdims=True), rgb.max(2, keepdims=True)
    colored = top - white > 0.15
    if (white > 0.9).mean() < 0.4 or colored.mean() > 0.1 or (~colored & (white > 0.12) & (white < 0.88)).mean() > 0.1:
        return os.link(source, target)
    paper, ink = (np.array([int(c[i:i + 2], 16) for i in (1, 3, 5)], dtype=np.float32) / 255 for c in (paper, ink))
    out = white * paper + (rgb - white) + (1 - top) * ink
    Image.fromarray((out.clip(0, 1) * 255).round().astype("uint8")).save(target, compress_level=1)


def vector(png):
    """Whether a plot is better as PDF. Heat maps get thin seams there, and very many points make it slow to open."""
    from PIL import Image
    if os.path.getsize(png[:-3] + "pdf") > 2e6:
        return False
    counts = sorted((n for n, _ in Image.open(png).convert("RGB").getcolors(1 << 24)), reverse=True)
    return sum(counts[:8]) > 0.92 * sum(counts)


def explain(output):
    """An error's name and message, the lines of the user's own code it passed through, and how many other steps there were."""
    parts = [re.sub(r"\x1b\[[\d;]*m", "", l) for l in output["traceback"]]
    name, message = output["ename"], output["evalue"].strip()
    if name == "ERROR":
        syntax = re.match(r"Error in parse\(text = input\): <text>:(\d+):\d+: (.*)", message)
        if syntax:
            return {"name": "Error", "message": syntax[2], "frames": [{"cell": 0, "line": int(syntax[1])}], "more": 0}
        name, _, message = message.partition(": ")
        return {"name": name, "message": message.strip(), "frames": [], "more": max(0, len(parts) - 1)}
    if any(l.startswith("Traceback") for l in parts):
        parts = "".join(parts).replace("\n  File ", "\n\0File ").replace("\n  Cell ", "\n\0Cell ").split("\0")
    first = max((i for i, l in enumerate(parts) if "Traceback (most recent call last)" in l), default=0)
    frames, more = [], 0
    for part in parts[first:]:
        cell = re.match(r"\s*Cell In\[(\d+)\], line (\d+)(?:, in ([\w.<>]+))?.*\n", part)
        code = cell and (re.search(r"^-+> *\d+ (.*)", part, re.M) or re.match(r" *(.*)", part[cell.end():]))
        if cell:
            frames.append({"cell": int(cell[1]), "line": int(cell[2]), "within": cell[3], "code": code[1].strip()})
        more += bool(re.match(r"\s*File ", part))
    if "Syntax" in name or name in ("IndentationError", "TabError"):
        message = re.sub(r"\s*\([^()]*, line \d+\)$", "", message)
    return {"name": name, "message": message, "frames": frames, "more": more}


def shown(output, colors=None):
    """What to draw for one notebook output."""
    kind = output["output_type"]
    if kind == "stream":
        return {"kind": "text", "text": text(output["text"])}
    if kind == "error":
        return {"kind": "error", "text": "\n".join(l for l in output["traceback"] if not re.fullmatch(r"(\x1b\[[\d;]*m|-)+", l)) or f"{output['ename']}: {output['evalue']}", "error": explain(output)}
    data = output["data"]
    for mime, ext in IMAGES.items():
        if mime in data:
            raw = text(data[mime])
            raw = raw.encode() if ext == "svg" else base64.b64decode(raw)
            path = f"{CACHE}/{hashlib.sha1(raw).hexdigest()}.{ext}"
            if not os.path.exists(path):
                with open(path, "wb") as f:
                    f.write(raw)
            metadata, night = output.get("metadata") or {}, path[:-len(ext)] + "night.png"
            drawn = metadata.get(mime, {}).get("studio_night")
            if drawn:
                with open(night, "wb") as f:
                    f.write(base64.b64decode(drawn))
            elif colors and ext != "svg" and not os.path.exists(night):
                recolor(path, night, *colors)
            return {"kind": "image", "path": path, "night": night if os.path.exists(night) else None, "figure": metadata.get("studio_figure")}
    plain = data.get("text/plain") or data.get("text/markdown")
    if not plain and "text/html" in data:
        plain = re.sub(r"\s*</tr>\s*", "\n", text(data["text/html"]))
        plain = html.unescape(re.sub(r"[ \t]*<[^>]+>", "", re.sub(r"\s*</t[dh]>\s*", "   ", plain))).strip()
    table = 'class="dataframe"' in text(data.get("text/html", "")) and ("r" if "text/markdown" in data else "python")
    return {"kind": "text", "text": text(plain or ""), "table": table or None}


def split(source):
    return source.splitlines(True) if "\r" not in source else [l + "\n" for l in source.split("\n")[:-1]] + [source.split("\n")[-1]]


def stored(kind, content):
    """A kernel message as a notebook output, laid out the way Jupyter saves it."""
    out = {"output_type": kind}
    if kind == "stream":
        return {"name": content["name"], **out, "text": split(content["text"])}
    if kind == "error":
        return {"ename": content["ename"], "evalue": content["evalue"], **out, "traceback": content["traceback"]}
    metadata = {k: {m: n for m, n in v.items() if m != "studio_night"} if isinstance(v, dict) else v for k, v in content.get("metadata", {}).items() if k != "studio_figure"}
    data = {k: split(v) if isinstance(v, str) and (k.startswith("text/") or k == "image/svg+xml") else v for k, v in content["data"].items()}
    out = {"data": data}
    if kind == "execute_result":
        out["execution_count"] = content["execution_count"]
    return {**out, "metadata": metadata, "output_type": kind}


def dump(nb):
    return json.dumps(nb, indent=1, ensure_ascii=False) + "\n"


def read(path):
    if os.path.exists(path) and os.path.getsize(path):
        with open(path, encoding="utf-8", newline="") as f:
            raw = f.read()
        nb = json.loads(raw)
    else:
        import uuid
        nb = {"cells": [{"cell_type": "code", "execution_count": None, "id": uuid.uuid4().hex[:8], "metadata": {}, "outputs": [], "source": []}],
              "metadata": {"kernelspec": {"display_name": "Python 3", "language": "python", "name": "python3"}, "language_info": {"name": "python"}},
              "nbformat": 4, "nbformat_minor": 5}
        raw = dump(nb)
    if nb.get("nbformat", 0) < 4:
        return emit(error="This notebook uses an old format. Convert it with: jupyter nbconvert --to notebook --inplace")
    meta = nb.get("metadata", {})
    spec = meta.get("kernelspec", {})
    lang = (spec.get("language") or meta.get("language_info", {}).get("name") or ("R" if spec.get("name") == "ir" else "python")).lower()
    cells = [{"type": c["cell_type"], "source": text(c["source"]), "count": c.get("execution_count"),
              "outputs": [shown(o) for o in c.get("outputs", [])]} for c in nb["cells"]]
    emit(raw=raw, lang=lang, kernel=spec.get("name"), cells=cells)


def write():
    """Rebuild the notebook from the edited cells, keeping everything that wasn't touched."""
    job = json.load(sys.stdin)
    nb = json.loads(job["raw"])
    old, new = nb["cells"], job["cells"]
    claimed = {c["orig"] for c in new if c.get("orig") is not None}

    def claim(cell, start, stop, test):
        for i in range(start, stop):
            if i not in claimed and old[i]["cell_type"] == cell["type"] and test(text(old[i]["source"])):
                claimed.add(i)
                cell["orig"] = i
                return
    for c in new:
        if c.get("orig") is None:
            claim(c, 0, len(old), lambda s: (s if c["type"] == "code" else s.strip("\n")) == c["source"])
    for n, c in enumerate(new):
        if c.get("orig") is None and c["type"] != "code":
            before = max((x["orig"] for x in new[:n] if x.get("orig") is not None), default=-1)
            after = next((x["orig"] for x in new[n + 1:] if x.get("orig") is not None), len(old))
            claim(c, before + 1, after, lambda s: True)
    cells = []
    for c in new:
        if c.get("orig") is not None:
            cell = old[c["orig"]]
        else:
            cell = {"cell_type": c["type"], "metadata": {}}
            if (nb["nbformat"], nb.get("nbformat_minor", 0)) >= (4, 5):
                import uuid
                cell["id"] = uuid.uuid4().hex[:8]
            if c["type"] == "code":
                cell = {"cell_type": "code", "execution_count": None, **{k: v for k, v in cell.items() if k != "cell_type"}, "outputs": []}
        was = text(cell.get("source", ""))
        if "source" not in cell or (was if c["type"] == "code" else was.strip("\n")) != c["source"]:
            cell["source"] = split(c["source"])
        if "outputs" in c:
            cell["outputs"] = []
            for o in map(json.loads, c["outputs"]):
                last = cell["outputs"][-1] if cell["outputs"] else {}
                if o["output_type"] == "stream" and last.get("output_type") == "stream" and last["name"] == o["name"]:
                    last["text"] = split(text(last["text"]) + text(o["text"]))
                else:
                    cell["outputs"].append(o)
            cell["execution_count"] = c.get("count")
        elif c.get("gone"):
            cell["outputs"] = [o for o in cell["outputs"] if o["output_type"] != "error"]
        cells.append(cell)
    nb["cells"] = cells
    raw = job["raw"] if nb == json.loads(job["raw"]) else dump(nb)
    with open(job["path"], "w", encoding="utf-8", newline="") as f:
        f.write(raw)
    emit(raw=raw)


def prune():
    """Images are remade when a notebook needs them, so old ones can go."""
    for f in os.scandir(CACHE):
        if time.time() - f.stat().st_mtime > 30 * 86400:
            os.remove(f)


async def kernel(job):
    prune()
    import asyncio, signal, subprocess
    from jupyter_client.manager import AsyncKernelManager
    lang, python = job["lang"], job["python"]
    km = AsyncKernelManager(kernel_name={"r": "ir", "python": "python3"}.get(lang) or job["kernel"])
    if lang == "python":
        if subprocess.run([python, "-c", "import sys, importlib.util as u; sys.exit(not u.find_spec('ipykernel'))"], capture_output=True).returncode:
            return emit(ev="dead", text=f"{python} has no ipykernel. Install it with:\nuv pip install --python {python} ipykernel")
        km.kernel_spec.argv = [python, "-Xfrozen_modules=off", "-m", "ipykernel_launcher", "-f", "{connection_file}"]
    await km.start_kernel(cwd=job["cwd"], stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)
    kc = km.client()
    kc.start_channels()
    names, hidden, status = {}, {}, {}

    def send(code, metadata=None, history=True):
        msg = kc.session.msg("execute_request", {"code": code, "silent": False, "store_history": history, "user_expressions": {},
                                                 "allow_stdin": True, "stop_on_error": history}, metadata=metadata or {})
        kc.shell_channel.send(msg)
        return msg["header"]["msg_id"]

    def quiet(kind, code):
        hidden[send(code, history=False)] = [kind, ""]

    def prepare():
        if lang == "python":
            quiet("setup", PYTHON.replace("SOURCE", repr(PYTHON_SOURCE)).replace("PATH", repr(job.get("path"))).replace("NIGHT", repr(job.get("night"))))
        elif lang == "r":
            quiet("setup", R + f"\noptions(width = {job['width']})" + ("" if job.get("rich") else "\noptions(jupyter.rich_display = FALSE)"))

    async def ready():
        try:
            await kc.wait_for_ready(timeout=60)
        except RuntimeError as e:
            if km.has_kernel and await km.is_alive():
                await km.shutdown_kernel(now=True)
            error = km.provisioner and km.provisioner.process
            detail = error.stderr.read().decode(errors="replace").strip() if error and error.stderr else ""
            emit(ev="dead", text=detail or str(e))
            os._exit(1)
        prepare()
        info = (await kc.kernel_info(reply=True))["content"]["language_info"]
        emit(ev="ready", version=info.get("version", ""))

    async def iopub():
        while True:
            msg = await kc.get_iopub_msg()
            parent, kind, c = msg["parent_header"].get("msg_id"), msg["msg_type"], msg["content"]
            if parent in hidden:
                if kind == "stream" and c["name"] == "stdout":
                    hidden[parent][1] += c["text"]
                elif kind == "error":
                    hidden[parent][1] = "\n".join(c["traceback"]) if hidden[parent][0] == "view" else ""
                elif kind == "status" and c["execution_state"] == "idle":
                    what, value = hidden.pop(parent)
                    if what == "vars":
                        emit(ev="vars", items=json.loads(value or "[]"))
                    elif isinstance(what, int):
                        emit(ev="suggest", id=what, items=json.loads(value or "[]"))
                    elif what == "view":
                        emit(ev="view", text=value)
                continue
            run = names.get(parent)
            if run is None:
                continue
            if kind == "status" and c["execution_state"] == "busy":
                emit(ev="begin", id=run)
            elif kind == "status" and c["execution_state"] == "idle":
                await finish(parent, "idle")
            elif kind == "clear_output":
                emit(ev="clear", id=run)
            elif kind in ("stream", "display_data", "execute_result", "error", "update_display_data"):
                update = kind == "update_display_data"
                kind = "display_data" if kind == "update_display_data" else kind
                emit(ev="output", id=run, update=update, raw=json.dumps(stored(kind, c), ensure_ascii=False), **shown({"output_type": kind, **c}, job.get("night") if lang == "r" else None))

    async def finish(parent, part, reply=None):
        got = status.setdefault(parent, {})
        got[part] = reply or True
        if "idle" in got and "reply" in got:
            content = got["reply"]
            emit(ev="done", id=names.pop(parent), status=content["status"], count=content.get("execution_count"))
            del status[parent]
            if lang in ("python", "r") and not names:
                quiet("vars", "__import__('_studio').variables()" if lang == "python" else ".studio_vars()")

    async def shell():
        while True:
            msg = await kc.get_shell_msg()
            parent, kind, c = msg["parent_header"].get("msg_id"), msg["msg_type"], msg["content"]
            if kind == "execute_reply" and parent in names:
                if c["status"] in ("aborted", "abort"):
                    status.setdefault(parent, {})["idle"] = True
                await finish(parent, "reply", c)
            elif kind == "complete_reply" and parent in asked:
                emit(ev="complete", id=asked.pop(parent), items=c["matches"][:300], start=c["cursor_start"],
                     types=[t.get("type") for t in c.get("metadata", {}).get("_jupyter_types_experimental", [])][:300])
            elif kind == "is_complete_reply" and parent in asked:
                emit(ev="whole", id=asked.pop(parent), status=c["status"], indent=c.get("indent", ""))

    async def stdin():
        while True:
            msg = await kc.get_stdin_msg()
            if msg["msg_type"] == "input_request":
                emit(ev="input", prompt=msg["content"]["prompt"], secret=msg["content"]["password"])

    async def watch():
        while True:
            await asyncio.sleep(1)
            if not restarting and not await km.is_alive():
                error = km.provisioner and km.provisioner.process
                emit(ev="dead", text="The kernel stopped." + ("\n" + re.sub(r"(?m)^.*Kernel is running over TCP.*\n?", "", error.stderr.read().decode(errors="replace"))[-2000:] if error and error.stderr else ""))
                os._exit(1)

    asked, restarting = {}, False
    await ready()
    tasks = [asyncio.create_task(t()) for t in (iopub, shell, stdin, watch)]
    reader = asyncio.StreamReader(limit=2**26)
    await asyncio.get_running_loop().connect_read_pipe(lambda: asyncio.StreamReaderProtocol(reader), sys.stdin)
    asyncio.get_running_loop().add_signal_handler(signal.SIGTERM, reader.feed_eof)
    while line := await reader.readline():
        m = json.loads(line)
        op = m["op"]
        if op == "run":
            names[send(m["code"], {"studio_keep": bool(m.get("keep"))})] = m["id"]
        elif op == "complete":
            asked[kc.complete(m["code"], m["pos"])] = m["id"]
        elif op == "suggest":
            quiet(m["id"], f"print(__import__('json').dumps(__import__('_studio').suggest({m['before']!r}, {m['after']!r})))")
        elif op == "whole":
            asked[kc.is_complete(m["code"])] = m["id"]
        elif op == "view":
            quiet("view", f"__import__('_studio').view({m['name']!r})" if lang == "python" else f".studio_view({json.dumps(m['name'])})")
        elif op == "input":
            kc.input(m["value"])
        elif op == "interrupt":
            await km.interrupt_kernel()
        elif op == "restart":
            restarting = True
            for t in tasks:
                t.cancel()
            names.clear(); hidden.clear(); status.clear(); asked.clear()
            await km.restart_kernel(now=True)
            await ready()
            tasks = [asyncio.create_task(t()) for t in (iopub, shell, stdin, watch)]
            restarting = False
    for t in tasks:
        t.cancel()
    await km.shutdown_kernel(now=True)


if __name__ == "__main__":
    os.makedirs(CACHE, exist_ok=True)
    if sys.argv[1] == "read":
        read(sys.argv[2])
    elif sys.argv[1] == "write":
        write()
    elif sys.argv[1] == "vector":
        print(*filter(vector, sys.argv[2:]), sep="\n")
    elif sys.argv[1] == "night":
        for name in sys.argv[4:]:
            recolor(name, name[:-3] + "night.png", *sys.argv[2:4])
    else:
        import asyncio
        asyncio.run(kernel(json.loads(sys.argv[2])))
