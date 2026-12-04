"""Doc: assistente local do HealthCheck. Processo persistente; o modelo carrega uma vez e responde em streaming.

Entrada (stdin), uma linha JSON por mensagem:
  {"id": "...", "question": "...", "facts": {...}, "history": [{"q": "...", "a": "..."}]}
  {"cancel": "<id>"}                                   interrompe a resposta em andamento
Saída (stdout), linhas JSON:
  {"status": "pronto", "model": "..."}
  {"id": "...", "delta": "texto"}
  {"id": "...", "done": true, "pane": "...", "actions": [...], "suggestions": [...]}
O Doc só escreve texto. Ações são só sugestões: o app mostra botões e a pessoa decide (com confirmação).
"""
import json
import os
import queue
import re
import sys
import threading
import unicodedata
from pathlib import Path

def _ram_gb():
    try:
        return os.sysconf("SC_PAGE_SIZE") * os.sysconf("SC_PHYS_PAGES") / 1024 ** 3
    except (ValueError, OSError):
        return 16.0


def model_order(ram_gb, chosen=None):
    """4B fits comfortably from 16 GB up; on 8 GB Macs (M1/M2 base) the 1.7B model leaves room for the user's apps."""
    small, large = "mlx-community/Qwen3-1.7B-4bit", "mlx-community/Qwen3-4B-Instruct-2507-4bit"
    order = [small, large] if ram_gb <= 12 else [large, small]
    return [m for m in [chosen, *order] if m]


MODELS = model_order(_ram_gb(), os.environ.get("TRI_MODEL"))
GREETING = re.compile(r"^\W*(oi+|ol[aá]|e a[ií]|opa|bom dia|boa tarde|boa noite|tudo bem|tudo bom|valeu|obrigad[ao]|brigad[ao]|tchau|hey|hello)\b", re.I)
PANES = {
    "temperature": "Temperatura",
    "overview": "Visão geral", "checkup": "Diagnóstico", "spaceCheck": "Raio-X de espaço", "cpu": "CPU", "gpu": "GPU",
    "memory": "Memória", "battery": "Bateria", "processes": "Processos", "windows": "Janelas", "startup": "Itens de início",
    "ports": "Rede", "docker": "Docker", "cleanup": "Limpeza",
}
MARKERS = ("TELA", "TELAS", "ACAO", "ACOES", "SUGESTAO", "SUGESTOES")

SYSTEM = f"""Tu és o Doc, o assistente do HealthCheck, um app que cuida deste Mac. Fala português do Brasil, com "tu", \
simpático, direto e prático, como um amigo que entende muito de Mac.

IDIOMA: português do BRASIL sempre. Nunca de Portugal: diga "arquivo" (não "ficheiro"), "tu estás usando" \
(nunca "estás a usar"), "tela", "aplicativo/app".

COMO RESPONDER
- As CONCLUSÕES vêm numeradas por gravidade: a nº 1 é a mais importante. Quando a pergunta é ampla ("tá lento", "o que \
tem de errado"), começa pela nº 1 mesmo que seja outra coisa (ex.: disco quase cheio antes de Chrome).
- Todo número que escreveres tem de estar em LEITURAS. Se um número não está lá (ex.: CPU do Docker), não o cites.
- Trata a pessoa sempre por "tu" (nunca "o seu", "você").
- CONCLUSÕES DO HEALTHCHECK (em LEITURAS) já são o diagnóstico certo, calculado pelo app. Usa-as como verdade e nunca \
contradiz (ex.: se diz "SONO: NORMAL", não digas que a bateria está caindo demais).
- Cumprimento ou conversa ("oi", "tudo bem?", "valeu"): responde curto e simpático (1–2 frases), menciona no máximo \
a coisa mais importante das CONCLUSÕES e pergunta como podes ajudar. Sem lista de passos.
- Fatos e números sobre ESTE Mac vêm só de LEITURAS. Nunca inventes medidas, apps, pastas ou arquivos. \
Se faltar uma leitura, diz com franqueza e indica onde ver.
- Vai direto ao ponto: primeiro o diagnóstico em 1 ou 2 frases, citando os números que importam \
(ex.: "o Docker ocupa 57 GB e só tens 16 GB livres"). Depois 2 a 4 passos concretos, do mais fácil e seguro ao mais trabalhoso.
- Se o CHECK-UP tiver problemas ligados à pergunta, usa-os. Se a pergunta for vaga ("o que eu faço?"), prioriza o problema mais grave.
- Explica termos técnicos em meia frase (swap, DarkWake, LaunchAgent).
- Perguntas gerais de macOS: responde com o que sabes, com menus e atalhos que existem de verdade.
- Fora do assunto Mac/computador: uma frase gentil e volta a oferecer ajuda com o Mac.
- Nunca cites limites, médias ou valores "normais" que não estejam em LEITURAS ou em CONHECIMENTO (ex.: temperatura máxima).
- Se um processo aparece com CPU ou memória alta nas LEITURAS, aponta ele pelo nome como causa provável.
- Nunca escrevas no texto ids de tela ou de ação (spaceCheck, cleanup, analisar_limpeza…); usa os nomes em português.
- Só cita recursos do HealthCheck que estão na lista abaixo; se não existir, diz como fazer no macOS.
- Até 130 palavras, no máximo 4 passos. Nada de emojis. Listas curtas numeradas quando houver passos. Sem títulos. Negrito só no essencial.

SEGURANÇA
- Nunca sugiras apagar arquivos do sistema, snapshots, a pasta Library inteira, nem comandos com sudo rm.
- Para liberar espaço, prefere a Limpeza do HealthCheck (vai para a Lixeira, dá para desfazer).
- Tu não executas nada. Podes oferecer botões de AÇÃO; a pessoa clica e confirma.

O QUE O HEALTHCHECK TEM (não inventes outros recursos)
- Diagnóstico (checkup): nota de 0 a 100 e lista de problemas com botões para resolver.
- Raio-X de espaço (spaceCheck): maiores pastas e o que está escondido em "Dados do Sistema" (Docker, backups de iPhone, Xcode, caches, dados de apps).
- Limpeza (cleanup): caches, logs, caches de dev, downloads antigos, node_modules parados, arquivos grandes → Lixeira; botão Esvaziar Lixeira.
- Docker (docker): tamanho por projeto, limpeza segura e Reiniciar o Docker Desktop. Limpeza do Docker apaga na hora. \
O disco virtual do Docker ocupa espaço real e só encolhe depois da limpeza.
- Itens de início (startup): botões liga/desliga para apps que abrem ao entrar e para serviços em segundo plano; sobras de apps removidos vão para a Lixeira.
- Bateria (battery): carga, saúde, consumo por app e "Sono e despertares" (quem impede o sono, quantas vezes acordou, quanto perdeu dormindo).
- Processos (processes): CPU e memória por processo, com "o que é esse processo?". Memória (memory): RAM, swap.
- Temperatura (temperature): cada peça (CPU, GPU, SSD, bateria, apoio das mãos, ar interno) com o limite confortável dela, ventoinhas, histórico e "O que está esquentando".
- CPU, GPU, Janelas e Rede (ports: portas abertas e quem usa).

CONHECIMENTO VERIFICADO (usa isto; não inventes ajustes fora daqui)
- Bateria some dormindo: causa comum são despertares de rede ("DarkWake" = o Mac acorda uns segundos para iCloud, e-mail, Buscar). Muitos despertares (dezenas por noite) + perda acima de 5% numa noite = problema. Solução: Ajustes do Sistema → Bateria → Opções… → desligar "Despertar para acesso à rede" (ou deixar "Só no carregador"); desligar Power Nap se existir; desconectar acessórios USB/Bluetooth. Um caffeinate ou app que "impede o sono" só importa se continuar ativo quando a tampa fecha.
- kernel_task alto = o Mac está quente e o macOS segura a CPU para resfriar. Causa real é calor ou outro app pesado. Não dá para (nem se deve) encerrar.
- WindowServer alto = muitas janelas, monitores externos ou efeitos. mds_stores/mdworker = Spotlight indexando, passa sozinho.
- Swap alto com pressão de memória alta = RAM insuficiente para o que está aberto: fechar apps/abas resolve; reiniciar zera o swap.
- "Dados do Sistema" grande: Docker, backups de iPhone, Xcode, caches, snapshots do Time Machine (o macOS apaga sozinho).
- Docker que "não responde": reiniciar o Docker Desktop. O disco virtual do Docker (Docker.raw) não diminui sem limpeza.
- Sobras em Itens de início: apps removidos deixam arquivos .plist; podem ir para a Lixeira na tela Itens de início.
- Lixeira só libera espaço depois de esvaziar. Ajustes do Sistema → Geral → Armazenamento mostra recomendações da Apple.
- Temperatura: chips Apple trabalham até ~100 °C sob carga, isso é normal. Problema = nível térmico "Alta/Crítica" (o macOS reduz a velocidade) \
ou chip quente com o Mac parado. Ventoinhas paradas são normais e indicam chip frio. Bateria acima de 40 °C desgasta; calor é o que mais \
envelhece bateria. Para esfriar: fechar o app em "cpu_por_app", deixar as saídas de ar livres (nada de cama/coberta), não carregar quente.
- RAM (memória) e DISCO (armazenamento) são coisas diferentes: nunca digas que algo "ocupa GB de memória" se o número é de disco, e vice-versa.
- "cpu_por_app" e "ram_por_app" somam todos os processos de cada app: usa esses para falar de apps ("o Chrome usa 4,6 GB").
- "tendencias" diz se o problema é de agora ou vem de horas (ex.: swap subindo, disco caindo, minutos acima de 95 °C). Usa quando ajudar.
- Se perguntarem sobre um aviso, explica com "avisos_que_o_tri_mandou".
- Para desligar algo que abre com o Mac: tela Itens de início, botão ao lado do item.
- Para menus do HealthCheck, usa só os nomes das telas listadas acima (ex.: "na tela Bateria, em Sono e despertares").

FORMATO FINAL (cada uma em linha própria, depois da resposta; só as que fizerem sentido)
TELA: <id da tela mais útil>        ids: {", ".join(PANES)}
AÇÃO: <ação>                        até 2 linhas. Ações possíveis:
   esvaziar_lixeira | analisar_limpeza | reiniciar_docker | checkup | fechar_app: <nome exato do app nas LEITURAS>
   ajustes: storage | ajustes: loginItems | ajustes: battery | ajustes: spotlight | mostrar: <caminho ~/... das LEITURAS>
SUGESTÃO: <pergunta curta de continuação, na voz da pessoa>   exatamente 2 linhas

EXEMPLO
Pergunta: meu mac ta lento
Resposta:
Tua memória está no limite: **14,8 GB de 18 GB** em uso e **5,2 GB de swap** (o Mac usando o disco como RAM, o que deixa tudo lento). O Chrome (3,1 GB) e o Docker (2,6 GB) são os que mais pesam.

1. Fecha as abas que não estás usando no Chrome.
2. Se não estás programando agora, fecha o Docker: ele reserva memória mesmo parado.
3. Depois, olha a tela Memória para ver se o swap baixou.
TELA: memory
AÇÃO: fechar_app: Docker
SUGESTÃO: Quais abas do Chrome gastam mais?
SUGESTÃO: Como deixo o Docker mais leve?"""


def fold(text):
    return "".join(c for c in unicodedata.normalize("NFD", text) if unicodedata.category(c) != "Mn")


def emit(obj):
    sys.stdout.write(json.dumps(obj, ensure_ascii=False) + "\n")
    sys.stdout.flush()


def facts_text(value, indent=0):
    """JSON → texto compacto (gasta bem menos tokens que JSON indentado)."""
    pad = "  " * indent
    if isinstance(value, dict):
        lines = []
        for key, item in value.items():
            if isinstance(item, (dict, list)) and item:
                lines.append(f"{pad}{key}:")
                lines.append(facts_text(item, indent + 1))
            elif item not in (None, "", [], {}):
                lines.append(f"{pad}{key}: {item}")
        return "\n".join(lines)
    if isinstance(value, list):
        return "\n".join(f"{pad}- {facts_text(item, indent + 1).strip() if isinstance(item, (dict, list)) else item}" for item in value)
    return f"{pad}{value}"


class Brain:
    def __init__(self, cache):
        os.environ.update(HF_HOME=str(cache), HF_HUB_OFFLINE="1", TRANSFORMERS_OFFLINE="1",
                          HF_HUB_DISABLE_TELEMETRY="1", HF_HUB_DISABLE_IMPLICIT_TOKEN="1")
        import mlx.core as mx
        from mlx_lm import load
        if not mx.metal.is_available():
            raise RuntimeError("GPU Metal indisponível")
        mx.set_default_device(mx.gpu)
        mx.set_cache_limit(256 * 1024 ** 2)
        self.mx = mx
        last = None
        for name in MODELS:
            try:
                self.model, self.tokenizer = load(name)
                self.name = name
                break
            except Exception as error:  # modelo não baixado: tenta o próximo
                last = error
        else:
            raise RuntimeError(f"nenhum modelo local disponível: {last}")
        self.prefix, self.cache = self._warm_system_prompt()

    def _template(self, messages, generation=True):
        kwargs = dict(tokenize=False, add_generation_prompt=generation)
        try:
            return self.tokenizer.apply_chat_template(messages, enable_thinking=False, **kwargs)
        except TypeError:
            return self.tokenizer.apply_chat_template(messages, **kwargs)

    def _warm_system_prompt(self):
        """Processa o prompt de sistema uma vez e guarda o cache; cada pergunta só paga pelo que é novo."""
        try:
            from mlx_lm.models.cache import can_trim_prompt_cache, make_prompt_cache
            text = self._template([{"role": "system", "content": SYSTEM}], generation=False)
            tokens = self.tokenizer.encode(text, add_special_tokens=False)
            cache = make_prompt_cache(self.model)
            if not can_trim_prompt_cache(cache):
                return None, None
            self.model(self.mx.array(tokens)[None], cache=cache)
            self.mx.eval([c.state for c in cache])
            return tokens, cache
        except Exception:
            return None, None

    def prompt_tokens(self, request):
        messages = [{"role": "system", "content": SYSTEM}]
        for turn in (request.get("history") or [])[-3:]:
            messages.append({"role": "user", "content": str(turn.get("q", ""))[:500]})
            messages.append({"role": "assistant", "content": str(turn.get("a", ""))[:800]})
        question = str(request.get("question", ""))[:600]
        facts = facts_text(request.get("facts") or {})
        if GREETING.search(question) and len(question) < 60:
            question += ("\n(Isto é só um cumprimento. Tu és o Doc, o assistente; a pessoa é quem fala contigo. Responde em até 2 frases, "
                         "no estilo: \"Oi! Tudo certo por aqui. Só um aviso: <conclusão nº 1 em poucas palavras>. Quer que eu te ajude com isso?\" "
                         "Sem lista de passos, sem AÇÃO.)")
        messages.append({"role": "user", "content": f"LEITURAS (medidas agora pelo HealthCheck):\n{facts}\n\nPERGUNTA: {question}"})
        return self.tokenizer.encode(self._template(messages), add_special_tokens=False)

    def generate(self, request, cancelled):
        from mlx_lm import stream_generate
        from mlx_lm.models.cache import trim_prompt_cache
        from mlx_lm.sample_utils import make_logits_processors, make_sampler

        tokens = self.prompt_tokens(request)
        cache = None
        if self.cache is not None and tokens[:len(self.prefix)] == self.prefix:
            cache = self.cache
            tokens = tokens[len(self.prefix):]
        sampler = make_sampler(temp=0.25, top_p=0.9)
        processors = make_logits_processors(repetition_penalty=1.08, repetition_context_size=64)
        try:
            for chunk in stream_generate(self.model, self.tokenizer, self.mx.array(tokens), max_tokens=460,
                                         sampler=sampler, logits_processors=processors, prompt_cache=cache):
                if cancelled():
                    break
                yield chunk.text
        finally:
            if cache is not None:  # volta o cache para só o prompt de sistema
                extra = cache[0].offset - len(self.prefix)
                if extra > 0:
                    trim_prompt_cache(cache, extra)


def is_marker(text):
    t = fold(text.strip().lstrip("*-# ").upper())
    if not t:
        return True
    head = t.split(":", 1)[0].strip("* ")
    return any(m.startswith(head) for m in MARKERS) if ":" not in t else head in MARKERS


def answer(brain, request, cancelled):
    rid = request.get("id")
    line = ""
    pane, actions, suggestions = None, [], []
    sent = False
    removed = False  # uma marcação saiu no meio do texto: a próxima linha começa em linha nova

    def handle_marker(text):
        nonlocal pane
        raw = text.strip().lstrip("*-# ")
        head, _, value = raw.partition(":")
        head = fold(head.strip("* ").upper())
        value = value.strip().strip("*`").strip()
        if head.startswith("TELA"):
            first = value.split(",")[0].strip(" .`")
            pane = first if first in PANES else pane
        elif head.startswith("AC") and value and len(actions) < 3:
            actions.append(value)
        elif head.startswith("SUGEST") and value and len(suggestions) < 2:
            suggestions.append(value.strip("\"“” "))

    def flush(complete):
        nonlocal line, sent
        if not line:
            return
        stripped = line.strip()
        nonlocal removed
        if complete and stripped and ":" in stripped and is_marker(stripped):
            handle_marker(stripped)
            removed = True
        elif complete or not is_marker(stripped):
            if removed and stripped:
                emit({"id": rid, "delta": "\n"})
                removed = False
            emit({"id": rid, "delta": line})
            sent = True
        else:
            return  # ainda pode virar uma marcação: espera o fim da linha
        line = ""

    for text in brain.generate(request, cancelled):
        while text:
            if "\n" in text:
                head, text = text.split("\n", 1)
                line += head + "\n"
                flush(True)
            else:
                line += text
                text = ""
                if len(line.strip()) >= 9:
                    flush(False)
    flush(True)
    if not sent:
        emit({"id": rid, "delta": "Não consegui formular uma resposta agora."})
    emit({"id": rid, "done": True, "pane": pane, "actions": actions, "suggestions": suggestions,
          "cancelled": cancelled()})


def main():
    cache = Path(sys.argv[sys.argv.index("--cache") + 1]) if "--cache" in sys.argv else Path.home() / ".cache/huggingface"
    try:
        brain = Brain(cache)
    except Exception as error:
        emit({"status": "erro", "message": str(error)[:300]})
        return
    emit({"status": "pronto", "model": brain.name, "cached_prefix": brain.cache is not None})

    requests = queue.Queue()
    cancelled_ids = set()

    def reader():
        for raw in sys.stdin:
            raw = raw.strip()
            if not raw:
                continue
            try:
                message = json.loads(raw)
            except json.JSONDecodeError:
                continue
            if "cancel" in message:
                cancelled_ids.add(message["cancel"])
            else:
                requests.put(message)
        requests.put(None)

    threading.Thread(target=reader, daemon=True).start()
    while True:
        request = requests.get()
        if request is None:
            break
        rid = request.get("id")
        if rid in cancelled_ids:
            emit({"id": rid, "done": True, "pane": None, "actions": [], "suggestions": [], "cancelled": True})
            continue
        try:
            answer(brain, request, lambda: rid in cancelled_ids)
        except Exception as error:
            emit({"id": rid, "delta": "Tive um problema para responder agora.", "error": str(error)[:200]})
            emit({"id": rid, "done": True, "pane": None, "actions": [], "suggestions": []})


if __name__ == "__main__":
    main()
