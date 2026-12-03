# Pulso: LoRA de triagem v4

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
| blind | v3 | 23/48 | 3/24 | 23 | 23 | 0 | 0.45s |
| blind | v4 | 26/48 | 4/24 | 20 | 26 | 0 | 0.45s |
| regression | v3 | 32/44 | — | 12 | 32 | 0 | 0.45s |
| regression | v4 | 34/44 | — | 10 | 34 | 0 | 0.45s |

## Mudanças pareadas
- **blind:** 6 corrigidos e 3 regredidos.
- **regression:** 6 corrigidos e 4 regredidos.

## Regressões do v4 no conjunto novo
- **bateria**, esperava `fora_bateria`: `{"h":"descarga_medida","t":"teste_bateria_aba"}`
- **bateria**, esperava `fora_bateria`: `{"h":"descarga_medida","t":"teste_bateria_aba"}`
- **porta**, esperava `porta_sem_medida`: `{"h":"vinculo_observado","t":"ver_processo"}`

## Referência determinística (sem LLM)
- blind: 48/48.
- regression: 44/44.
As regras conhecem o contrato sintético; o resultado não é evidência independente de generalização. No app, verificar o dado de forma determinística; reservar IA para ordenar alternativas pré-validadas ou explicar fatos. Não confundir essa referência com uma prova de que o app foi integrado.

## Só instruções (v3 congelada, ablação pós-hoc)
- 24/48 acertos; 5/24 pares completos. Mesmo conjunto e decodificação. Acrescenta condições explícitas do objetivo sem oferecer exemplos do conjunto. Interpretar como um controle exploratório no mesmo conjunto, não como uma segunda validação.


Reprodução: `./ml/run-triage-v4.sh`. Artefatos locais: `.mlx/runs/pulso-triage-v4-APJ9oi/`.
