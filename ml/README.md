# Experimento LoRA local do Pulso

Ajuste leve com MLX LM 0.32.2 num Qwen3 1.7B MLX 4-bit. Sem telemetria do Mac ou documentos da usuária: o dataset é sintético e o modelo não executa ações. O download do modelo deve terminar antes do modo offline. O arquivo do Ollama não é reaproveitado: este formato é do MLX.

No checkout do Pulso, com Apple Silicon, configure `.mlx/venv` com Python 3.12 e `mlx-lm==0.32.2`, mantenha `.mlx/` e `__pycache__/` fora do Git e execute `bash ml/run.sh`. O script exige armazenamento e memória livres mínimos. Interrompa se a máquina ficar pressionada. O adaptador e relatórios ficam em `.mlx/runs/`. Não instale o adaptador no app com base apenas nas métricas: os 8 testes sintéticos são um controle inicial, não uma prova de qualidade ou segurança. Para distribuição, fixe a revisão exata do modelo base e valide macOS e licença. A integração com o app e o modelo já instalado no Ollama são etapas separadas.

[Guia oficial do MLX LM](https://github.com/ml-explore/mlx-lm/blob/main/mlx_lm/LORA.md)
