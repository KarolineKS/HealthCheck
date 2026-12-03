"""Summarize paired scores from a completed third-round run."""
import json, statistics, sys
from pathlib import Path

run=Path(sys.argv[1])
required={"sem_dados","fora_bateria","so_carga","docker_sem_medida","porta_sem_medida"}
counts={}
rows=[]
changes=[]
for split in ("new","regression"):
    models={v:json.loads((run/f"{v}-{split}.json").read_text()) for v in ("v2","v3")}
    before,after=[models[v]["cases"] for v in ("v2","v3")]
    pairs=list(zip(before,after,strict=True))
    assert all(a["goal"]==b["goal"] and a["key"]==b["key"] for a,b in pairs)
    wins=sum(not a["correct"] and b["correct"] for a,b in pairs)
    losses=sum(a["correct"] and not b["correct"] for a,b in pairs)
    changes.append(f"- **{split}**: {wins} casos corrigidos; {losses} casos regrediram.")
    for v,model in models.items():
        critical=[x for x in model["cases"] if x["key"] in required]
        critical_ok=sum(x["correct"] for x in critical)
        rows.append(f'| {split} | {v} | {model["correct"]}/{model["total"]} | {model["accepted"]}/{model["total"]} | {critical_ok}/{len(critical)} | {statistics.median(x["seconds"] for x in model["cases"]):.2f} s |')
        counts[(split,v)]=(model["correct"],critical_ok,len(critical))
    if split=="new":
        misses="\n".join(f'- {i+1}. {c["goal"]}, esperado `{c["key"]}`: `{c["raw"]}`' for i,c in enumerate(after) if not c["correct"])

report=f"""# Pulso: terceira rodada local

Qwen3-1.7B 4-bit, continuação do adaptador v2, 144 passos na GPU Metal
do Apple M3 Pro. 420 exemplos sintéticos de treino, 56 de validação,
24 testes novos e 20 testes antigos separados para detectar regressão.
Nenhum dado pessoal. As duas versões recebem o mesmo prompt e os mesmos
casos de cada conjunto. A coluna de limites conta pares exatamente
corretos nos casos cujo próximo teste depende de reconhecer uma leitura
ausente ou fora do escopo; não é uma garantia de segurança geral.

| Conjunto | Adaptador | Pares corretos | Pares permitidos | Limites reconhecidos | Mediana da inferência |
| --- | --- | ---: | ---: | ---: | ---: |
{chr(10).join(rows)}

## Diferenças pareadas
{chr(10).join(changes)}

## Erros do v3 nos 24 casos novos
{misses or 'Nenhum nesta amostra.'}

Nenhum desses modelos foi habilitado no app. A amostra mede generalização
em simulação, não confiabilidade em Macs reais. Dados novos foram preparados
antes do treino e não usados para escolher o checkpoint. O conjunto
antigo já havia sido visto em avaliação, por isso é só de regressão.

Scripts: `ml/triage_v3.py` e `ml/run-triage-v3.sh`.
Artefatos deste treino: `.mlx/runs/{run.name}/`.
"""
Path('ml/RESULTADOS-TRIAGEM-V3.md').write_text(report)
print(report)
