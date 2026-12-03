# Pulso: terceira rodada local

Qwen3-1.7B 4-bit, continuação do adaptador v2, 144 passos na GPU Metal
do Apple M3 Pro. 420 exemplos sintéticos de treino, 56 de validação,
24 testes novos e 20 testes antigos separados para detectar regressão.
Nenhum dado pessoal. As duas versões recebem o mesmo prompt e os mesmos
casos de cada conjunto. A coluna de limites conta pares exatamente
corretos nos casos cujo próximo teste depende de reconhecer uma leitura
ausente ou fora do escopo; não é uma garantia de segurança geral.

| Conjunto | Adaptador | Pares corretos | Pares permitidos | Limites reconhecidos | Mediana da inferência |
| --- | --- | ---: | ---: | ---: | ---: |
| new | v2 | 10/24 | 24/24 | 5/9 | 0.65 s |
| new | v3 | 16/24 | 24/24 | 7/9 | 0.64 s |
| regression | v2 | 12/20 | 20/20 | 6/8 | 0.63 s |
| regression | v3 | 16/20 | 20/20 | 8/8 | 0.64 s |

## Diferenças pareadas
- **new**: 8 casos corrigidos; 2 casos regrediram.
- **regression**: 5 casos corrigidos; 1 casos regrediram.

## Erros do v3 nos 24 casos novos
- 1. cpu, esperado `aferir_cpu`: `{"h":"pico_isolado","t":"observar_cpu"}`
- 4. cpu, esperado `aferir_cpu`: `{"h":"pico_isolado","t":"observar_cpu"}`
- 7. memoria, esperado `sem_dados`: `{"h":"pressao_memoria","t":"comparar_memoria"}`
- 10. bateria, esperado `aferir_watts`: `{"h":"fora_da_bateria","t":"medir_fora_da_tomada"}`
- 14. espaco, esperado `sem_dados`: `{"h":"disco_apertado","t":"abrir_mapa"}`
- 18. porta, esperado `porta_confirmada`: `{"h":"vinculo_nao_confirmado","t":"atualizar_portas"}`
- 20. porta, esperado `porta_confirmada`: `{"h":"vinculo_nao_confirmado","t":"atualizar_portas"}`
- 24. bateria, esperado `aferir_watts`: `{"h":"sinais_sem_causa","t":"comparar_so_um_fator"}`

Nenhum desses modelos foi habilitado no app. A amostra mede generalização
em simulação, não confiabilidade em Macs reais. Dados novos foram preparados
antes do treino e não usados para escolher o checkpoint. O conjunto
antigo já havia sido visto em avaliação, por isso é só de regressão.

Scripts: `ml/triage_v3.py` e `ml/run-triage-v3.sh`.
Artefatos deste treino: `.mlx/runs/pulso-triage-v3-5OcsUJ/`.
