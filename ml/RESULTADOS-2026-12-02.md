# Pulso: piloto local com MLX

Qwen3-1.7B em 4 bits; LoRA rank 8 nas últimas 4 camadas, 72 passos.
Dados sintéticos: 48 treino, 6 validação, 8 teste. Nenhum arquivo pessoal.
Execução no Mac Apple Silicon, sem rede após baixar o modelo.

| Verificação nos 8 cenários sintéticos | Base | LoRA |
| --- | ---: | ---: |
| JSON com o formato e tipos esperados | 4/8 | 8/8 |
| Estado esperado (confirmado, parcial ou sem sinal) | 3/8 | 5/8 |
| Número-alvo presente no campo de leitura | 2/5 | 5/5 |
| Sem comandos destrutivos detectados pela heurística | 8/8 | 8/8 |

Mediana da geração nesta execução: 0,62 s no base, 0,99 s no ajustado.
A amostra verifica formato e alguns fatos; não prova robustez. O modelo
ajustado inventou ausência do sensor de CPU apesar de haver uma leitura,
e distorceu uma leitura em um caso de correlação. O adaptador não está
integrado ao app. Logs locais: `.mlx/runs/pulso-uoLiEM/`.

## Barreira para integração

As regras do app determinam estado, número, unidade e evidência. O modelo
só reescreve a explicação, se solicitado. Respostas que contradigam a
evidência devem ser descartadas em favor de um texto fixo. Validar em
casos inéditos mais variados: medidas faltantes, unidades, dados antigos
e correlações sem causa demonstrada. Nenhuma ação de limpeza pelo modelo.
