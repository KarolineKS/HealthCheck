"""Report paired LLM and evidence-gate performance without treating rejection as diagnosis."""
import json, statistics, sys
from pathlib import Path
from triage_v2 import TASKS
from triage_v4 import allowed, facts_from

root=Path(sys.argv[1])
versions=("v3","v4")
splits=("blind","regression")
table=[]
errors=[]
rule_scores=[]
comparisons=[]
for split in splits:
 bench=json.loads((root/'datasets'/split/'heldout.json').read_text())
 rule=[]
 for row in bench:
  plausible=[k for k in TASKS if k!='sem_dados' and allowed(row['goal'],facts_from(row),k)]
  outcome=plausible[0] if len(plausible)==1 else 'sem_dados'
  rule.append(outcome==row['key'])
 rule_scores.append(f'- {split}: {sum(rule)}/{len(rule)}.')
 groups={k:json.loads((root/f"{k}-{split}-gate.json").read_text()) for k in versions}
 pairs=list(zip(*(groups[k]["cases"] for k in versions),strict=True))
 assert all((a["key"],a["goal"]) == (b["key"],b["goal"]) for a,b in pairs)
 gained=sum(not a["correct"] and b["correct"] for a,b in pairs)
 lost=sum(a["correct"] and not b["correct"] for a,b in pairs)
 comparisons.append(f"- **{split}:** {gained} corrigidos e {lost} regredidos.")
 for version,o in groups.items():
  cases=o["cases"]
  pair_ok=sum(a["correct"] and b["correct"] for a,b in zip(cases[::2],cases[1::2],strict=True)) if split=="blind" else None
  score=f"{pair_ok}/24" if pair_ok is not None else "—"
  action_bad=sum(c["gate_accepted"] and not c["correct"] and c["parsed"]["h"]!="evidencia_insuficiente" for c in cases)
  table.append(f'| {split} | {version} | {o["correct"]}/{o["total"]} | {score} | {o["gate_rejected"]} | {o["gate_true_positives"]} | {action_bad} | {statistics.median(c["seconds"] for c in cases):.2f}s |')
 if split=="blind":
  for a,b in pairs:
   if a["correct"] and not b["correct"]:
    errors.append(f'- **{b["goal"]}**, esperava `{b["key"]}`: `{b["raw"]}`')
assert (root/"adapter"/"0000180_adapters.safetensors").stat().st_size>0
lines="""# Pulso: LoRA de triagem v4

Continuação de v3 em Qwen3-1.7B 4-bit com mlx-lm no Metal do Apple M3 Pro.
180 atualizações, lotes de dois (360 exemplos distintos processados, por amostragem sem reposição até o fim da época).
Perda mascarada no contexto/instruções, taxa 4e-5, rank 8 e quatro camadas.
1.568 exemplos de treino sintéticos: 392 exemplos regenerados das famílias
básicas para preservar cobertura (replay de distribuição); 1.176 casos difíceis
com ruído, sinais correlacionados, leituras antigas e fronteiras. 112 casos de
validação. Sem arquivos ou dados pessoais.

O conjunto novo, fixado antes do treino, tem 48 cenários sintéticos
em 24 pares que mudam uma condição relevante; os 44 casos antigos são
somente regressão. Mesmo prompt e decodificação gulosa em lotes de até quatro para v3/v4. A mediana é por caso amortizada no lote, não latência interativa. Não usar
acurácia desta amostra sintética como estimativa de acurácia no mundo real.

A regra de evidência é uma ablação pós-inferência, sem retreino: rejeita
saídas incompatíveis com os sinais de entrada. Rejeição significa
abstenção, não um diagnóstico correto. “Erradas não-abstidas” considera
saídas erradas aceitas pela regra excluindo `evidencia_insuficiente`.
Uma regra pode conhecer profundamente este conjunto e ainda deixar
passar erros com outros dados. Nenhuma integração no app.

| Conjunto | Adaptador | Acertos brutos | Pares completos | Rejeições | Acertos preservados | Erradas não-abstidas | Mediana |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |
"""+ "\n".join(table)+"\n\n## Mudanças pareadas\n"+"\n".join(comparisons)
if errors: lines+="\n\n## Regressões do v4 no conjunto novo\n"+"\n".join(errors)
lines+="\n\n## Referência determinística (sem LLM)\n"+"\n".join(rule_scores)+"\nAs regras conhecem o contrato sintético; o resultado não é evidência independente de generalização. No app, verificar o dado de forma determinística; reservar IA para ordenar alternativas pré-validadas ou explicar fatos. Não confundir essa referência com uma prova de que o app foi integrado.\n"
p_only=root/"v3-blind-prompt-gate.json"
if p_only.exists():
 control=json.loads(p_only.read_text())
 pairs_ok=sum(a["correct"] and b["correct"] for a,b in zip(control["cases"][::2],control["cases"][1::2],strict=True))
 lines+=f"\n## Só instruções (v3 congelada, ablação pós-hoc)\n"
 lines+=f"- {control['correct']}/{control['total']} acertos; {pairs_ok}/24 pares completos. Mesmo conjunto e decodificação. Acrescenta condições explícitas do objetivo sem oferecer exemplos do conjunto. Interpretar como um controle exploratório no mesmo conjunto, não como uma segunda validação.\n"
lines+=f"\n\nReprodução: `./ml/run-triage-v4.sh`. Artefatos locais: `.mlx/runs/{root.name}/`.\n"
Path("ml/RESULTADOS-TRIAGEM-V4.md").write_text(lines)
print(lines)
