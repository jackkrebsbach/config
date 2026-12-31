"""Names from a note's kernel, asked over Molten's own connection."""
import ast, gc, json, signal
from queue import Empty
import pynvim
from bridge import PYTHON_SOURCE
from molten.moltenbuffer import MoltenKernel
from molten.outputbuffer import OutputBuffer
from molten.outputchunks import OutputStatus
from molten.runtime import JupyterRuntime
from molten.runtime_state import RuntimeState


# Cells deleted from the note stay: their output may still come, or undo may bring them back.
# Those that phd-cells.lua replaced end before they begin.
def clear_empty_spans(self):
    for span in list(self.outputs):
        if span.end < span.begin:
            self._delete_cell(span, quiet=True)


# Molten's text showed for a moment before it was collected. It now goes beside the window.
def show_virtual_output(self, anchor):
    if self.virt_hidden or (self.displayed_status == OutputStatus.DONE and self.virt_text_id is not None):
        return
    self.displayed_status, row = self.output.status, anchor.lineno
    info = self.nvim.funcs.getwininfo(self.nvim.current.window.handle)[0]
    shape = (info["wincol"], row, info["width"] - info["textoff"], info["height"])
    lines, _ = self.build_output_text(shape, anchor.bufno, True)
    if len(lines) > self.options.virt_text_max_lines:
        lines = self.truncate_lines(lines, self.options.virt_text_max_lines)
    mark = {"virt_text": [[line, "Normal"] for line in lines], "virt_text_win_col": 9999}
    if self.virt_text_id is not None:
        mark["id"] = self.virt_text_id
    self.virt_text_id = self.nvim.funcs.nvim_buf_set_extmark(anchor.bufno, self.extmark_namespace, row, 0, mark)


# Molten waits forever for a kernel that has died. Start it again, like Jupyter does.
molten_tick = MoltenKernel.tick


def tick(self):
    molten_tick(self)
    if self.runtime.is_ready() and not self.runtime.kernel_manager.is_alive():
        for cell in self.outputs.values():
            if cell.output.status != OutputStatus.DONE:
                cell.output.status, cell.output.success = OutputStatus.DONE, False
        self.restart()
        self.nvim.exec_lua("require('studio.live').stopped(...)", self.kernel_id, async_=True)


# A busy or starting R never reads the request to stop.
runtime_deinit = JupyterRuntime.deinit


def deinit(self):
    runtime_deinit(self)
    if self.state != RuntimeState.IDLE:
        self.kernel_manager.signal_kernel(signal.SIGKILL)


JupyterRuntime.deinit = deinit
MoltenKernel.clear_empty_spans = clear_empty_spans
MoltenKernel.tick = tick
OutputBuffer.show_virtual_output = show_virtual_output

SETUP = f"""
def _load():
    import sys, types
    m = types.ModuleType("_studio")
    exec({PYTHON_SOURCE!r}, m.__dict__)
    m.get_ipython, sys.modules["_studio"] = get_ipython, m
_load()
del _load
"""


def connection(kernel):
    import molten
    plugin = next(o for o in gc.get_referrers(molten.Molten) if isinstance(o, molten.Molten))
    client = plugin.molten_kernels[kernel].runtime.kernel_client
    if not hasattr(client, "asked"):
        client.asked, get = set(), client.get_iopub_msg

        # Molten takes every message for output of the cell that is running.
        def others(*args, **options):
            while (msg := get(*args, **options))["parent_header"].get("msg_id") in client.asked:
                pass
            return msg
        client.get_iopub_msg = others
    return client


def reply(client, sent):
    client.asked.add(sent)
    while (msg := client.get_shell_msg(timeout=1.5))["parent_header"].get("msg_id") != sent:
        pass
    return msg["content"]


def names(client, query):
    if query["lang"] == "r":
        return reply(client, client.complete(query["before"], len(query["before"])))["matches"][:1000]
    want = {"found": f"__import__('json').dumps(__import__('_studio').suggest({query['before']!r}, {query['after']!r}))"}
    for code in ("", SETUP):
        found = reply(client, client.execute(code, silent=True, store_history=False, user_expressions=want, allow_stdin=False))["user_expressions"]["found"]
        if found["status"] == "ok":
            return json.loads(ast.literal_eval(found["data"]["text/plain"]))
    return []


@pynvim.plugin
class Names:
    def __init__(self, nvim):
        self.nvim = nvim

    @pynvim.function("NoteNames", sync=False)
    def ask(self, args):
        kernel, ask, query = args
        try:
            found = names(connection(kernel), query)
        except Empty:
            found = []
        self.nvim.exec_lua("require('studio.live').answer(...)", ask, found, async_=True)
