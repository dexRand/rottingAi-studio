"""Unit tests for the handwriting OCR helpers (stdlib only, no model/network).

    python3 -m unittest discover -s tests -v
"""
from __future__ import annotations

import base64
import json
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

from services import handwriting  # noqa: E402

PNG_BYTES = b"\x89PNG\r\n\x1a\nfake-page"


class RequestBuilderTests(unittest.TestCase):
    def test_system_prompt_and_image_only(self) -> None:
        request = handwriting.build_chat_request(PNG_BYTES)

        system, user = request["messages"]
        self.assertEqual(system, {"role": "system", "content": handwriting.DEFAULT_PROMPT})
        self.assertEqual(user["role"], "user")
        self.assertEqual(len(user["content"]), 1)
        self.assertEqual(user["content"][0]["type"], "image_url")

    def test_png_is_base64_encoded_as_data_url(self) -> None:
        request = handwriting.build_chat_request(PNG_BYTES)
        url = request["messages"][1]["content"][0]["image_url"]["url"]

        self.assertTrue(url.startswith("data:image/png;base64,"))
        self.assertEqual(base64.b64decode(url.split(",", 1)[1]), PNG_BYTES)

    def test_custom_prompt_and_mime(self) -> None:
        request = handwriting.build_chat_request(
            PNG_BYTES, "transcribe", mime="image/jpeg"
        )

        self.assertEqual(request["messages"][0]["content"], "transcribe")
        url = request["messages"][1]["content"][0]["image_url"]["url"]
        self.assertTrue(url.startswith("data:image/jpeg;base64,"))

    def test_body_is_json_serializable(self) -> None:
        request = handwriting.build_chat_request(PNG_BYTES)
        self.assertIsInstance(json.dumps(request), str)

    def test_one_image_per_request(self) -> None:
        content = handwriting.build_chat_request(PNG_BYTES)["messages"][1]["content"]
        images = [part for part in content if part["type"] == "image_url"]
        texts = [part for part in content if part["type"] == "text"]
        self.assertEqual(len(images), 1)
        self.assertEqual(len(texts), 0)

    def test_greedy_decoding_and_thinking_off(self) -> None:
        request = handwriting.build_chat_request(PNG_BYTES)
        self.assertEqual(request["temperature"], 0)
        self.assertEqual(request["max_tokens"], handwriting.MAX_OUTPUT_TOKENS)
        self.assertEqual(request["chat_template_kwargs"], {"enable_thinking": False})


class AliasCaptureTests(unittest.TestCase):
    def test_extracts_alias_from_cmdline(self) -> None:
        cmdline = (
            "/usr/bin/llama-server --model /m/Qwen3.5-4B.gguf "
            "--alias qwen3.5-4b --port 8081 "
        )
        self.assertEqual(handwriting.running_alias(cmdline), "qwen3.5-4b")

    def test_accepts_equals_form(self) -> None:
        self.assertEqual(
            handwriting.running_alias("llama-server --alias=qwen3.5-9b"),
            "qwen3.5-9b",
        )

    def test_missing_or_similar_flag_returns_none(self) -> None:
        self.assertIsNone(handwriting.running_alias("llama-server --model x"))
        self.assertIsNone(handwriting.running_alias("llama-server --alias-file x"))

    def test_alias_maps_back_to_role(self) -> None:
        env = {
            "BASE_ALIAS": "qwen3.5-9b",
            "LITE_ALIAS": "qwen3.5-4b",
            "CTF_ALIAS": "whiterabbitneo-7b",
        }
        aliases = handwriting.role_aliases(env)

        self.assertEqual(handwriting.alias_to_role("qwen3.5-4b", aliases), "lite")
        self.assertEqual(handwriting.alias_to_role("qwen3.5-9b", aliases), "base")
        self.assertEqual(
            handwriting.alias_to_role("whiterabbitneo-7b", aliases), "ctf"
        )

    def test_ocria_and_unknown_aliases_are_not_roles(self) -> None:
        aliases = handwriting.role_aliases({"LITE_ALIAS": "qwen3.5-4b"})

        self.assertIsNone(handwriting.alias_to_role(handwriting.ALIAS, aliases))
        self.assertIsNone(handwriting.alias_to_role("custom", aliases))
        self.assertIsNone(handwriting.alias_to_role(None, aliases))

    def test_role_aliases_ignores_missing_variables(self) -> None:
        self.assertEqual(handwriting.role_aliases({"BASE_ALIAS": ""}), {})


class ExtractMarkdownTests(unittest.TestCase):
    def test_plain_string_content(self) -> None:
        payload = {"choices": [{"message": {"content": "# Title\n\nbody"}}]}
        self.assertEqual(handwriting.extract_markdown(payload), "# Title\n\nbody")

    def test_content_parts_are_joined(self) -> None:
        payload = {
            "choices": [
                {
                    "message": {
                        "content": [
                            {"type": "text", "text": "# Title\n"},
                            {"type": "text", "text": "body"},
                        ]
                    }
                }
            ]
        }
        self.assertEqual(handwriting.extract_markdown(payload), "# Title\nbody")

    def test_whole_page_markdown_fence_is_stripped(self) -> None:
        payload = {"choices": [{"message": {"content": "```markdown\n# Title\nbody\n```"}}]}
        self.assertEqual(handwriting.extract_markdown(payload), "# Title\nbody")

    def test_non_markdown_fence_is_kept(self) -> None:
        payload = {"choices": [{"message": {"content": "```python\nprint(1)\n```"}}]}
        self.assertEqual(handwriting.extract_markdown(payload), "```python\nprint(1)\n```")

    def test_missing_choices_raises(self) -> None:
        with self.assertRaises(ValueError):
            handwriting.extract_markdown({})
        with self.assertRaises(ValueError):
            handwriting.extract_markdown({"choices": []})

    def test_missing_text_raises(self) -> None:
        with self.assertRaises(ValueError):
            handwriting.extract_markdown({"choices": [{"message": {}}]})


class TranscribeTests(unittest.TestCase):
    def test_empty_transcription_raises(self) -> None:
        # A page the model transcribes to nothing must fail, not pass silently.
        with tempfile.NamedTemporaryFile(suffix=".png") as f:
            f.write(PNG_BYTES)
            f.flush()
            with mock.patch.object(
                handwriting,
                "post_chat",
                return_value={"choices": [{"message": {"content": ""}}]},
            ):
                with self.assertRaises(RuntimeError):
                    handwriting.transcribe_page(Path(f.name))


if __name__ == "__main__":
    unittest.main()
