# Priorizar o próximo passo (experimento v5)

Mudança de tarefa: o app fornece opções pré-verificadas e contexto. A IA
escolhe um ID, sem criar fatos, comandos ou ações. LoRA continuado de v4
no Qwen3-1.7B 4-bit, mlx-lm offline na GPU Metal do M3 Pro. Foram 144
passos de batch 2: 288 exemplos apresentados de um conjunto sintético
de 1.280 (80 de validação). Nenhum arquivo, histórico ou imagem pessoal.

O teste, congelado antes do treino, tem 96 cenários: 40 pares em que a
preferência vira de rapidez para benefício, e 16 sem opção dentro do
prazo. A ordem dos IDs varia. O gabarito segue uma regra explícita de
prioridade, não julgamentos humanos. Isto mede execução da regra em dados
sintéticos, não o valor do modelo para casos reais.

| Métrica | v4, tarefa nova | v5 |
| --- | ---: | ---: |
| Respostas no formato e catálogo | 0/96 | 96/96 |
| Escolhas que passam o filtro de permissões | 0/96 | 72/96 |
| Escolhas corretas | 0/96 | 25/96 |
| Pares com ambas as escolhas corretas | 0/40 | 4/40 |
| Reconheceu que não havia opção | 0/16 | 0/16 |

O controle v4 falhou no formato, então o ganho frente ao v4 não demonstra
qualidade suficiente pari passu. Mesmo após corrigir o formato, v5 errou
75% aproximadamente e não reconheceu ausência de opção. Uma regra simples
que ordena pelas próprias condições que definem o gabarito é a referência
apropriada; usar o modelo para isto não mostrou valor. Não usar v5 no app.

O Tri usa fatos lidos e respostas pré-verificadas; resolve primeiro por
regra e usa MLX, opcionalmente, só para escolher um tópico explicativo do
catálogo quando não há correspondência direta. O modelo recebe apenas a
pergunta de ajuda; não recebe snapshots do Mac, não é exposto a ferramentas
de execução e não realiza ações. O treino v5 não entra nesse caminho.

Reproduzir: `./ml/run-ranking-v5.sh`; adaptador e casos detalhados:
`.mlx/runs/pulso-ranking-v5-Gyafl7/`.
