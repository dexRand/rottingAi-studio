"""Handwriting OCR through a temporary OCRia-1 vision-model swap.

The printed-document path (``scripts/parse-docs.sh``) uses LiteParse + OCRia-nano
and stays untouched. Handwriting is a rare opt-in exception: stop the running
model, load ``OCRia-1`` in llama-server with its ``mmproj``, transcribe one page
per request, then restore the previous role.

Everything that can be tested without llama-server, the model or the network is
pure standard library: the OpenAI-compatible request builder, the alias/role
capture from ``/proc/<pid>/cmdline`` and the response extraction. Rendering and
the HTTP call are here too, but they only run on real hardware.
"""
from __future__ import annotations

import base64
import json
import os
import re
import shutil
import subprocess
import sys
import urllib.request
from collections.abc import Mapping, Sequence
from pathlib import Path

# Downloaded into $MODELS_DIR by `./ai download ocria` (Q8_0 only).
MODEL_FILE = "OCRia-1-Q8_0.gguf"
MMPROJ_FILE = "mmproj-OCRia-1-f16.gguf"
ALIAS = "ocria-1"

DEFAULT_DPI = 300

# The model card uses num_predict 24576 at ctx 32768. llama.cpp clamps the
# request to the context left after the page image; a very dense page can hit
# that limit and lose the tail of the transcription. Raise OCRIA_CTX if needed.
MAX_OUTPUT_TOKENS = 24576
_PROMPT_FILE = Path(__file__).resolve().parent.parent / "config" / "ocria-prompt.txt"
_FALLBACK_PROMPT = (
    "Transcribe this page to Markdown. Keep the reading order, headings, lists "
    "and tables. Output only the Markdown, no commentary."
)


def load_system_prompt(path: Path = _PROMPT_FILE) -> str:
    """Read the OCRia-1 system prompt; fall back to a short instruction."""
    try:
        text = path.read_text(encoding="utf-8").strip()
    except OSError:
        return _FALLBACK_PROMPT
    return text or _FALLBACK_PROMPT


# The model card ships this prompt as the system message. It is part of the
# model's expected format (tables, charts, page furniture), so keep it aligned.
DEFAULT_PROMPT = load_system_prompt()

# roles.conf defines <ROLE>_ALIAS for these; OCRia is deliberately NOT a role.
ROLE_NAMES = ("base", "lite", "ctf")

_ALIAS_RE = re.compile(r"(?:^|\s)--alias(?:=|\s+)(\S+)")


def build_chat_request(
    image_png: bytes,
    prompt: str = DEFAULT_PROMPT,
    *,
    mime: str = "image/png",
) -> dict:
    """Build the OpenAI-compatible body for one page (system + image only)."""
    encoded = base64.b64encode(image_png).decode("ascii")
    return {
        "messages": [
            {"role": "system", "content": prompt},
            {
                "role": "user",
                "content": [
                    {
                        "type": "image_url",
                        "image_url": {"url": f"data:{mime};base64,{encoded}"},
                    },
                ],
            },
        ],
        "temperature": 0,
        "max_tokens": MAX_OUTPUT_TOKENS,
        "chat_template_kwargs": {"enable_thinking": False},
    }


def running_alias(cmdline: str) -> str | None:
    """Return the ``--alias`` value from a NUL-joined process cmdline."""
    match = _ALIAS_RE.search(cmdline or "")
    return match.group(1).strip("'\"") if match else None


def role_aliases(env: Mapping[str, str]) -> dict[str, str]:
    """Map alias -> role using the ``<ROLE>_ALIAS`` variables from roles.conf."""
    aliases: dict[str, str] = {}
    for role in ROLE_NAMES:
        alias = env.get(f"{role.upper()}_ALIAS")
        if alias:
            aliases[alias] = role
    return aliases


def alias_to_role(alias: str | None, aliases: Mapping[str, str]) -> str | None:
    """Return the role that owns ``alias``, or None if it is not a role."""
    if not alias:
        return None
    return aliases.get(alias)


def _strip_outer_fence(text: str) -> str:
    """Drop a ```markdown ... ``` wrapper around the whole transcription."""
    lines = text.strip().splitlines()
    if (
        len(lines) >= 2
        and lines[0].strip().lower() in ("```", "```markdown", "```md")
        and lines[-1].strip() == "```"
    ):
        return "\n".join(lines[1:-1]).strip()
    return text


def extract_markdown(payload: Mapping) -> str:
    """Extract ``choices[0].message.content`` from a chat-completions reply."""
    choices = payload.get("choices") or []
    if not choices:
        raise ValueError("response has no choices")
    message = choices[0].get("message") or {}
    content = message.get("content")
    if isinstance(content, str):
        return _strip_outer_fence(content)
    if isinstance(content, list):
        parts = [
            part.get("text", "")
            for part in content
            if isinstance(part, dict) and part.get("type") in (None, "text")
        ]
        return _strip_outer_fence("".join(parts))
    raise ValueError("response has no textual content")


def render_pages(path: Path, out_dir: Path, dpi: int = DEFAULT_DPI) -> list[Path]:
    """Render a PDF (or convert an image) to one PNG per page at ``dpi``."""
    out_dir.mkdir(parents=True, exist_ok=True)
    suffix = path.suffix.lower()
    if suffix == ".pdf":
        pdftoppm = shutil.which("pdftoppm")
        if not pdftoppm:
            raise RuntimeError(
                "pdftoppm not found: install poppler-utils to render PDF pages"
            )
        prefix = out_dir / "page"
        subprocess.run(
            [pdftoppm, "-r", str(dpi), "-png", str(path), str(prefix)],
            check=True,
        )
        pages = sorted(out_dir.glob("page-*.png"))
        if not pages:
            raise RuntimeError(f"pdftoppm produced no pages for {path}")
        return pages
    if suffix == ".png":
        return [path]
    dest = out_dir / f"{path.stem}.png"
    return [_image_to_png(path, dest)]


def _image_to_png(path: Path, dest: Path) -> Path:
    try:
        from PIL import Image  # type: ignore[import-not-found]
    except ImportError as exc:  # pragma: no cover - exercised only on hardware
        raise RuntimeError(
            f"{path.name}: Pillow not installed; install it or convert the image to PNG"
        ) from exc
    with Image.open(path) as image:  # pragma: no cover - needs Pillow
        if image.mode not in ("1", "L", "LA", "RGB", "RGBA"):
            image = image.convert("RGB")
        image.save(dest, "PNG")
    return dest


def post_chat(url: str, body: Mapping, api_key: str | None = None) -> dict:
    """POST a chat-completions body to llama-server and return the JSON reply."""
    data = json.dumps(body).encode("utf-8")
    request = urllib.request.Request(
        url, data=data, headers={"Content-Type": "application/json"}
    )
    if api_key:
        request.add_header("Authorization", f"Bearer {api_key}")
    timeout = float(os.environ.get("HANDWRITING_TIMEOUT", "3600"))
    with urllib.request.urlopen(request, timeout=timeout) as response:
        return json.loads(response.read().decode("utf-8"))


def transcribe_page(
    image: Path,
    *,
    prompt: str = DEFAULT_PROMPT,
    port: int | None = None,
    api_key: str | None = None,
) -> str:
    """Transcribe one PNG page through the running OCRia-1 llama-server."""
    if image.suffix.lower() != ".png":
        raise RuntimeError(f"expected a PNG page, got {image}")
    port = port if port is not None else int(os.environ.get("LLAMA_PORT", "8081"))
    api_key = api_key if api_key is not None else os.environ.get("LLAMA_API_KEY")
    body = build_chat_request(image.read_bytes(), prompt)
    payload = post_chat(
        f"http://127.0.0.1:{port}/v1/chat/completions", body, api_key=api_key
    )
    text = extract_markdown(payload)
    if not text.strip():
        raise RuntimeError(f"page {image.name} transcribed to empty text")
    return text


_USAGE = """usage:
  python3 -m services.handwriting role <cmdline>
  python3 -m services.handwriting render <file> <out-dir>
  python3 -m services.handwriting transcribe <page.png> [--out FILE] [--prompt TEXT]
"""


def _cmd_role(args: Sequence[str]) -> int:
    if len(args) != 1:
        raise ValueError("role needs the llama-server cmdline")
    alias = running_alias(args[0])
    role = alias_to_role(alias, role_aliases(os.environ))
    if role is None:
        return 1
    print(role)
    return 0


def _cmd_render(args: Sequence[str]) -> int:
    if len(args) != 2:
        raise ValueError("render needs <file> <out-dir>")
    for page in render_pages(Path(args[0]), Path(args[1])):
        print(page)
    return 0


def _cmd_transcribe(args: Sequence[str]) -> int:
    if not args:
        raise ValueError("transcribe needs a PNG page")
    image = Path(args[0])
    out: Path | None = None
    prompt = DEFAULT_PROMPT
    rest = list(args[1:])
    while rest:
        flag = rest.pop(0)
        if flag == "--out" and rest:
            out = Path(rest.pop(0))
        elif flag == "--prompt" and rest:
            prompt = rest.pop(0)
        else:
            raise ValueError(f"unknown option: {flag}")
    text = transcribe_page(image, prompt=prompt)
    if not text.endswith("\n"):
        text += "\n"
    if out is None:
        sys.stdout.write(text)
    else:
        out.write_text(text, encoding="utf-8")
    return 0


def main(argv: Sequence[str] | None = None) -> int:
    args = list(sys.argv[1:] if argv is None else argv)
    if not args or args[0] in ("-h", "--help"):
        sys.stdout.write(_USAGE)
        return 0
    command, rest = args[0], args[1:]
    try:
        if command == "role":
            return _cmd_role(rest)
        if command == "render":
            return _cmd_render(rest)
        if command == "transcribe":
            return _cmd_transcribe(rest)
        raise ValueError(f"unknown command: {command}")
    except (OSError, RuntimeError, ValueError) as exc:
        print(f"handwriting: {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
