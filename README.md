# HealthCheck

**A saúde do teu Mac, explicada.** App nativo de macOS que mostra como o Mac está, diz em português claro o que precisa de atenção e ajuda a resolver, sem tecniquês.

> **Versão de testes gratuita.** Teu feedback decide o que vem a seguir: [mandar feedback](https://github.com/KarolineKS/HealthCheck/issues/new/choose).

![Visão geral do HealthCheck: nota de saúde, o que precisa de atenção e os sinais vitais do Mac](docs/telas/overview.png)

## Baixar e instalar

1. Baixe o `HealthCheck-<versão>.dmg` na [última versão](https://github.com/KarolineKS/HealthCheck/releases/latest).
2. Abra o DMG e arraste o HealthCheck para a pasta Aplicativos.
3. Na primeira abertura, o macOS avisa que não consegue verificar o desenvolvedor, porque a versão de testes ainda não é notarizada pela Apple. Abra **Ajustes do Sistema → Privacidade e Segurança**, role até o aviso do HealthCheck e clique em **Abrir mesmo assim**. Só é preciso na primeira vez.

Depois disso o app se atualiza sozinho (dá para desligar em **Ajustes → Versão e atualizações**). Quem ainda está na 0.12 precisa baixar a versão nova à mão uma vez. Como o app ainda não é notarizado, o macOS pode pedir as permissões de novo depois de uma atualização.

O que saiu em cada versão: [CHANGELOG.md](CHANGELOG.md).

Precisa de um Mac com **Apple Silicon (M1 ou mais novo)** e **macOS 14 Sonoma** ou posterior.

## O que ele faz

- **Visão geral e Diagnóstico**: nota de saúde de 0 a 100 e a lista do que resolver primeiro, cada item com botão para resolver.
- **O que mudou no disco**: o que cresceu e o que diminuiu desde ontem e na última semana.
- **Limpeza segura**: cache por app, Docker, fotos iguais e o que pesa no disco (Raio-X). Tudo vai para a Lixeira antes, com desfazer.
- **Meus apps**: quanto cada app ocupa, quando foi usado, limpeza de cache e backup do app com as configurações numa pasta que tu escolhe.
- **Itens de início**: liga e desliga o que abre junto com o Mac.
- **Desempenho**: temperatura peça por peça em qualquer chip Apple, memória, CPU, GPU, processos e apps abertos.
- **Bateria**: carga, saúde, ciclos e medição de consumo antes e depois.
- **Doc**: assistente de IA que roda no próprio Mac e responde perguntas sobre ele, usando as leituras de verdade. Depois de uma ação, mede de novo e conta o resultado. O Doc é opcional: na tela **Doc**, clica em **Instalar** e o app baixa o modelo (1 GB no leve, para Macs de 8 GB; 2,3 GB no completo). Dá para remover quando quiser, e sem ele o resto do app funciona completo.
- **Glossário** com cada palavra técnica explicada, **avisos** quando algo sai do normal, **widget** e painel na **barra de menus**.

<p>
  <img src="docs/telas/checkup.png" width="32%" alt="Diagnóstico com nota de 0 a 100 e o que resolver primeiro">
  <img src="docs/telas/temperature.png" width="32%" alt="Temperatura de cada peça do Mac">
  <img src="docs/telas/glossary.png" width="32%" alt="Glossário com cada termo explicado">
</p>

## Privacidade

Tudo roda no teu Mac, sem conta e sem enviar teus dados para a internet. O app só usa a internet para duas coisas: ver no GitHub se saiu versão nova, uma vez por dia (dá para desligar), e baixar o modelo do Doc do Hugging Face, se tu clicar em Instalar. As perguntas e as leituras nunca saem do Mac. Nada é apagado, fechado ou desligado sem tu confirmar.

## Conectar a outro assistente de IA (MCP)

O HealthCheck também é um servidor MCP: assistentes como Claude, Cursor e Codex conseguem consultar a saúde do Mac. Pelo MCP tudo é só leitura.

```sh
claude mcp add healthcheck -- /Applications/HealthCheck.app/Contents/MacOS/HealthCheck --mcp
```

Ferramentas: `health_check` (nota e problemas), `vitals`, `ask_about_mac`, `top_apps` e `glossary`. O app mostra o passo a passo em **Dicas → Conectar**.

## Feedback e problemas

- [Mandar feedback ou ideia](https://github.com/KarolineKS/HealthCheck/issues/new?template=feedback.yml)
- [Contar um problema](https://github.com/KarolineKS/HealthCheck/issues/new?template=problema.yml)

Dentro do app, o botão **Feedback** (no rodapé da barra lateral) já abre o formulário com a versão e o modelo do Mac preenchidos.

## Bateria: medir antes e depois

Em **Bateria**, o HealthCheck separa a carga, a estimativa do macOS e a potência
instantânea de descarga. Se a potência não estiver disponível, ela não
aparece como zero. A tela não mede a tomada nem atribui watts a apps.

Use **Guardar referência**, mude uma coisa por vez e aguarde novas amostras.
A comparação usa medianas de janelas distintas com pelo menos quatro leituras
e 30 segundos em cada uma. Variações pequenas aparecem como inconclusivas.
Se a medição for interrompida ou a referência sair do histórico local em
memória, é preciso guardar outra. O resultado não é prova de causalidade.

## Para quem desenvolve

Compilar, testar, gerar o DMG e preparar versões assinadas: [docs/DESENVOLVIMENTO.md](docs/DESENVOLVIMENTO.md).

---

O Doc usa [MLX](https://github.com/ml-explore/mlx-swift) (MIT) e os modelos [Qwen3](https://huggingface.co/Qwen) (Apache 2.0). As atualizações usam o [Sparkle](https://sparkle-project.org) (MIT). As licenças completas vão dentro do app, em `Contents/Resources/Licencas.txt`.

© 2026 Karoline Kohls Stangherlin. Todos os direitos reservados.
