"""Tests for the Doc server's text handling (no model needed): python3 -I Tests/python/test_tri_server.py scripts"""
import io
import json
import sys
import unittest
from contextlib import redirect_stdout

sys.path.insert(0, sys.argv.pop(1) if len(sys.argv) > 1 else "scripts")
import tri_server as ts  # noqa: E402


class FakeBrain:
    def __init__(self, chunks):
        self.chunks = chunks

    def generate(self, request, cancelled):
        yield from self.chunks


def run(chunks):
    out = io.StringIO()
    with redirect_stdout(out):
        ts.answer(FakeBrain(chunks), {"id": "t1"}, lambda: False)
    events = [json.loads(l) for l in out.getvalue().splitlines() if l.strip()]
    text = "".join(e.get("delta", "") for e in events)
    done = [e for e in events if e.get("done")]
    return text, done[-1] if done else None


class AnswerTests(unittest.TestCase):
    def test_markers_are_removed_and_collected(self):
        text, done = run(["Teu disco está quase cheio.\n", "1. Abre o Raio-X.\n",
                          "TELA: spaceCheck\n", "AÇÃO: analisar_limpeza\n", "SUGESTÃO: O que mais ocupa espaço?\n"])
        self.assertNotIn("TELA", text)
        self.assertNotIn("AÇÃO", text)
        self.assertIn("Teu disco está quase cheio.", text)
        self.assertEqual(done["pane"], "spaceCheck")
        self.assertEqual(done["actions"], ["analisar_limpeza"])
        self.assertEqual(done["suggestions"], ["O que mais ocupa espaço?"])

    def test_markers_split_across_tokens(self):
        text, done = run(["Ok.\n", "TE", "LA: ", "mem", "ory\n", "AÇ", "ÃO: reiniciar_docker"])
        self.assertEqual(text.strip(), "Ok.")
        self.assertEqual(done["pane"], "memory")
        self.assertEqual(done["actions"], ["reiniciar_docker"])

    def test_unknown_pane_is_ignored(self):
        _, done = run(["Oi.\n", "TELA: hackear\n"])
        self.assertIsNone(done["pane"])

    def test_bold_markers_and_limits(self):
        _, done = run(["x\n", "**AÇÃO:** esvaziar_lixeira\n", "AÇÃO: a\n", "AÇÃO: b\n", "AÇÃO: c\n"])
        self.assertEqual(len(done["actions"]), 3)
        self.assertEqual(done["actions"][0], "esvaziar_lixeira")

    def test_normal_text_with_colon_is_kept(self):
        text, _ = run(["Dica: fecha o Chrome.\n", "Tela cheia: não.\n"])
        self.assertIn("Dica: fecha o Chrome.", text)
        self.assertIn("Tela cheia: não.", text)


class GreetingTests(unittest.TestCase):
    def test_greetings(self):
        for q in ["oi", "Oi tri, tudo bem?", "bom dia!", "valeu", "olá"]:
            self.assertTrue(ts.GREETING.search(q), q)

    def test_not_greetings(self):
        for q in ["meu mac tá lento", "o que é kernel_task?", "oitenta por cento de cpu?"]:
            self.assertFalse(ts.GREETING.search(q), q)


class FactsTextTests(unittest.TestCase):
    def test_nested_facts_render_compact(self):
        text = ts.facts_text({"memoria": {"em_uso": "14 GB"}, "conclusoes": ["1. DISCO: QUASE CHEIO"]})
        self.assertIn("14 GB", text)
        self.assertIn("1. DISCO: QUASE CHEIO", text)


class PromptTests(unittest.TestCase):
    def test_prompt_mentions_rules_that_tests_relied_on(self):
        for must in ["BRASIL", "nº 1", "RAM (memória) e DISCO", "avisos_que_o_tri_mandou", "Itens de início"]:
            self.assertIn(must, ts.SYSTEM, must)


class ModelChoiceTests(unittest.TestCase):
    def test_small_macs_start_with_the_small_model(self):
        self.assertTrue(ts.model_order(8)[0].endswith("1.7B-4bit"))
        self.assertTrue(ts.model_order(18)[0].endswith("4B-Instruct-2507-4bit"))
        self.assertEqual(ts.model_order(8, "meu/modelo")[0], "meu/modelo")
        self.assertEqual(len(ts.model_order(64)), 2)


if __name__ == "__main__":
    unittest.main(verbosity=1)
