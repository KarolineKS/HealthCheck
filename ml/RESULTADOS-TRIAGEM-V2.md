# Pulso: triagem v2 local no M3 Pro

## Método
- Qwen3-1.7B quantizado em 4 bits, continuação do LoRA v1 nas últimas 4 camadas, rank 8, 156 passos, batch 1, taxa 7e-5, seed 61. Treino e avaliação selecionaram explicitamente `mlx.gpu` no Apple M3 Pro, offline com os pesos já baixados.
- 252 casos gerados de treino, 42 de validação e 20 testes sintéticos escritos à parte, com contradições, sensores ausentes, leituras antigas e limiares. Nenhum dado pessoal. Perda de validação parcial observada: 0,623 no início → 0,023 ao fim, medida em 9 lotes por avaliação; não equivale à métrica de teste.
- A tarefa agora é escolher hipótese e próximo teste por IDs, não escrever diagnóstico. Um par aceito tem o formato correto e consta na lista; um par correto também coincide com o gabarito. Não compare diretamente com os oito testes de texto livre do piloto.
- Após observar confusão de formato, rodei uma análise de sensibilidade pós-hoc com o mesmo exemplo só de sintaxe para Base e V2. Mesmos casos: não é uma segunda amostra independente.

| Variante | Pares permitidos | Pares corretos | Geração (mediana) |
| --- | ---: | ---: | ---: |
| Base | 1/20 | 1/20 | 0.86 s |
| LoRA v1 | 3/20 | 3/20 | 0.70 s |
| LoRA v2 | 19/20 | 11/20 | 0.56 s |
| Base + exemplo de formato | 16/20 | 10/20 | 0.52 s |
| LoRA v2 + exemplo de formato | 20/20 | 12/20 | 0.57 s |

## Falhas na rodada com exemplo de formato
- caso 1 (espaco, gabarito disco): {"h":"sinais_sem_causa","t":"comparar_so_um_fator"}
- caso 4 (bateria, gabarito aferir_watts): {"h":"fora_da_bateria","t":"medir_fora_da_tomada"}
- caso 5 (cpu, gabarito aferir_cpu): {"h":"pico_isolado","t":"observar_cpu"}
- caso 7 (cpu, gabarito sem_dados): {"h":"pico_isolado","t":"observar_cpu"}
- caso 9 (memoria, gabarito aguardar_ram): {"h":"pressao_memoria","t":"comparar_memoria"}
- caso 11 (memoria, gabarito sem_dados): {"h":"pressao_memoria","t":"comparar_memoria"}
- caso 13 (docker, gabarito docker_com_medida): {"h":"docker_nao_responde","t":"atualizar_somente_leitura"}
- caso 17 (lentidao, gabarito conflito_sem_causa): {"h":"pressao_memoria","t":"comparar_memoria"}

## Decisão
O ganho de formato não basta. O ganho observado com o prompt mais claro foi
de dois casos, sem evidência de robustez em tão poucos exemplos. Não integrar
o adaptador ao app agora. As regras do app validam fatos, dados ausentes e
limiares. Um modelo só pode priorizar sugestões seguras filtradas pelo app,
com retorno determinístico quando não houver uma sugestão válida. Avaliar
com novos cenários antes de habilitar qualquer modo experimental.

Reprodução: `./ml/run-triage-v2.sh`. Artefatos do treino local:
`.mlx/runs/pulso-triage-v2-bzXN5c/`.
