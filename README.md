# HealthCheck

A saúde do teu Mac, explicada. App nativo de macOS (SwiftUI) que acompanha CPU, memória, disco, temperatura, bateria, processos, portas e Docker, diz em português claro o que precisa de atenção e ajuda a resolver.

- **Visão geral** com nota de saúde e os problemas mais importantes, cada um com botão para resolver.
- **Doc**, assistente de IA que roda no próprio Mac (MLX), responde perguntas sobre o teu Mac e manda alertas quando algo sai do normal.
- **Diagnóstico**, **Raio-X de espaço** e **Limpeza**: o que ocupa o disco, cache por app, Docker e fotos iguais (fica a original, as cópias vão para a Lixeira, com desfazer).
- **Temperatura** peça por peça (CPU, GPU, SSD, bateria) e ventoinhas.
- **Itens de início**: liga e desliga o que abre junto com o Mac.
- **Widget** de mesa e painel na barra de menus.

Tudo roda localmente, sem conta nem serviço remoto. O projeto ainda usa nomes técnicos antigos (pasta `Sources/Pulso`, identificador `local.pulso.app`) para preservar preferências e histórico.

## Conectar a outro assistente de IA (MCP)

O HealthCheck também é um servidor MCP. Qualquer assistente compatível (Claude, Cursor, Codex…) pode consultar a saúde do Mac. Tudo é só leitura: pelo MCP nada é apagado, fechado ou alterado.

```sh
claude mcp add healthcheck -- /Applications/HealthCheck.app/Contents/MacOS/Pulso --mcp
```

Ferramentas: `health_check` (nota e problemas), `vitals`, `ask_about_mac`, `top_apps` e `glossary`. O app mostra o passo a passo em Dicas → Conectar.

## Fluxo de trabalho

Gitflow: `main` tem só versões lançadas (com tag `vX.Y.Z`), `dev` recebe o trabalho do dia a dia, e cada mudança nasce num branch `feature/…` (ou `fix/…`) a partir da `dev`. Versões saem de `release/X.Y.Z`, que entra na `main` e volta para a `dev`. Commits pequenos, um assunto cada.

## Rodar no Mac

- macOS 14 Sonoma ou posterior.
- Xcode com Swift 5.10 ou posterior para compilar a partir do código.
- Docker CLI e um daemon acessível apenas para a tela Docker. O resto do app funciona sem Docker.

Na raiz do projeto:

```sh
swift run
swift test
```

Para conferir a tela Docker sem alterar recursos, compare a lista do app com `docker ps -a`, `docker images` e `docker volume ls` no mesmo contexto (`docker context show`). Com o daemon indisponível, a tela deve indicar o problema; com um daemon vazio, deve mostrar listas vazias. Não é necessário criar, parar ou apagar nada para essa conferência. Alguns sensores, como GPU e temperatura, variam conforme o hardware.

## Gerar um app e um DMG local

```sh
./scripts/build-app.sh
open dist/HealthCheck.app
./scripts/make-dmg.sh
```

O primeiro script compila Apple Silicon e Intel, junta as duas arquiteturas e cria `dist/HealthCheck.app` com ícone do Finder e Dock. O segundo gera `dist/HealthCheck-<versão>.dmg`: uma janela com o ícone do app, uma seta e a pasta Aplicativos, para instalar arrastando. O pacote local usa assinatura ad hoc e serve para teste nesta máquina. Para distribuir para outras pessoas, use o fluxo abaixo. Se o DMG local já existir, escolha outro nome de saída para preservá-lo.

No teste do pacote, confira se o app abre pelo Finder, se o Dock tem o ícone e se o painel da barra de menus aparece. Também vale comparar as telas de CPU e memória com o Monitor de Atividade. A ação explícita **Esvaziar Lixeira** usa o Finder e pode pedir autorização de Automação do macOS; não execute essa ação na máquina de uso diário para testar.

## Preparar uma versão pública

A distribuição é direta, fora da Mac App Store. O monitoramento do HealthCheck depende de observar processos e portas do sistema e conversar com o Docker; este pacote não habilita o App Sandbox. A versão pública é assinada com Developer ID, com Hardened Runtime, e notarizada pela Apple.

1. Instale o certificado **Developer ID Application** com sua chave privada no Chaves do Mac. Escolha um identificador de pacote definitivo, próprio do projeto, e mantenha-o nas próximas versões.
2. Crie um perfil do notarytool no Chaves. O comando abaixo pede as credenciais de forma interativa; não grave a senha em scripts nem no repositório.

   ```sh
   xcrun notarytool store-credentials pulso-notary
   security find-identity -v -p codesigning
   ```

3. Passe os valores reais. O script envia o DMG à Apple para notarização. Ele **não** publica uma release nem carrega arquivos para o GitHub.

   ```sh
   export PULSO_BUNDLE_ID='<identificador-definitivo>'
   export DEVELOPER_ID_APPLICATION='<nome completo Developer ID Application: …>'
   export NOTARY_PROFILE='pulso-notary'
   ./scripts/release.sh 0.1.0 1
   ```

   O script assina o app, empacota e assina o DMG, espera a resposta da Apple, anexa o ticket ao DMG e verifica assinatura, ticket e Gatekeeper. Se passar, os arquivos de distribuição ficam em `dist/releases/0.1.0/`: publique `HealthCheck-0.1.0.dmg` e, opcionalmente, `SHA256SUMS`. O JSON da submissão é para diagnóstico local. Se houver falha, o script indica onde deixou os arquivos de diagnóstico. Não distribua o resultado de uma execução que falhou.

4. Abra o DMG baixado em um Mac que não foi usado para compilar o app e arraste o HealthCheck para Aplicativos. Teste o lançamento e as telas sem desligar o Gatekeeper. Faça essa validação em Intel e Apple Silicon antes de anunciar suporte a ambos; um binário universal não substitui o teste nos dois.

[Empacotamento de software para distribuição pela Apple](https://developer.apple.com/documentation/xcode/packaging-mac-software-for-distribution) · [Guia do notarytool](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow)

## Instalar pelo Homebrew

O HealthCheck tem interface gráfica, então o Homebrew instala o `.app` via **Cask**. Depois de publicar o DMG notarizado em um endereço HTTPS estável, gere o cask com o arquivo final (depois de anexar o ticket):

```sh
mkdir -p "<caminho-do-tap>/Casks"
./scripts/generate-cask.sh 0.1.0 dist/releases/0.1.0/HealthCheck-0.1.0.dmg \
  '<URL-HTTPS-do-DMG>' '<URL-HTTPS-do-projeto>' > '<caminho-do-tap>/Casks/healthcheck.rb'
```

Execute o comando na raiz do HealthCheck e troque os valores entre sinais de menor e maior pelos endereços e pelo caminho reais. O gerador calcula o SHA-256 a partir do DMG fornecido; o arquivo publicado tem de ser idêntico. Para conferir antes de publicar o cask:

```sh
ruby -c "<caminho-do-tap>/Casks/healthcheck.rb"
brew tap "<dono>/<tap>"
# No Homebrew 6+, libere apenas este Cask para a auditoria do teu tap:
brew trust --cask "<dono>/<tap>/healthcheck"
brew audit --cask --online "<dono>/<tap>/healthcheck"
brew install --cask "<dono>/<tap>/healthcheck"
```

Substitua `<dono>/<tap>` pelo tap real. Os comandos Homebrew só funcionam depois de configurar esse tap e disponibilizar o DMG. O usuário pode instalar direto pelo DMG sem Homebrew.

[Homebrew Cask Cookbook](https://docs.brew.sh/Cask-Cookbook) · [Confiança em taps do Homebrew](https://docs.brew.sh/Tap-Trust)


## Direção de produto: HealthCheck e HealthCheck Prime

O HealthCheck gratuito responde a três perguntas rápidas: por que meu Mac está lento, o que está ocupando espaço e quem está usando esta porta. O painel principal prioriza sinais acionáveis; dados de CPU, GPU, Docker e conexões têm telas próprias. Monitoramento em tempo real, revisão de arquivos e ações básicas continuam na versão gratuita.

**Prime** é uma direção de produto, ainda não implementada. A primeira aposta é oferecer contexto quando o problema já passou: histórico local com retenção configurável, alertas opt-in de pressão de memória e disco (com limiares e intervalo entre avisos), e uma linha do tempo que correlacione picos com os apps ativos. Depois: relatórios exportáveis e perfis de monitoramento. Nenhuma limpeza automática por padrão; toda ação destrutiva pede confirmação. O lançamento da versão básica não depende de pagamentos, licença ou conta.

## Bateria: medir antes e depois

Em **Bateria**, o HealthCheck separa a carga, a estimativa do macOS e a potência
instantânea de descarga. Se a potência não estiver disponível, ela não
aparece como zero. A tela não mede a tomada nem atribui watts a apps.

Use **Guardar referência**, mude uma coisa por vez e aguarde novas amostras.
A comparação usa medianas de janelas distintas com pelo menos quatro leituras
e 30 segundos em cada uma. Variações pequenas aparecem como inconclusivas.
Se a medição for interrompida ou a referência sair do histórico local em
memória, é preciso guardar outra. O resultado não é prova de causalidade.
