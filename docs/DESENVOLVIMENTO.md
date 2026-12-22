# Desenvolvimento

Como compilar, testar e gerar versões do HealthCheck. Até a 0.12 o projeto se chamava Pulso por dentro; `LegacyMigration.swift` traz as preferências e o histórico de quem atualiza.

## Fluxo de trabalho

Gitflow: `main` tem só versões lançadas (com tag `vX.Y.Z`), `dev` recebe o trabalho do dia a dia, e cada mudança nasce num branch `feature/…` (ou `fix/…`) a partir da `dev`. Versões saem de `release/X.Y.Z`, que entra na `main` e volta para a `dev`. Commits pequenos, um assunto cada. A CI (`.github/workflows/ci.yml`) compila e roda os testes em cada PR e push na `dev` e na `main`.

## Rodar no Mac

- macOS 14 Sonoma ou posterior.
- Mac com Apple Silicon e Xcode 26 ou posterior (Swift 6.2, exigido pelo MLX) para compilar a partir do código.
- O componente Metal do Xcode, para o Doc: `xcodebuild -downloadComponent MetalToolchain` (cerca de 840 MB).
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

O primeiro script compila para Apple Silicon e cria `dist/HealthCheck.app` com ícone do Finder e Dock, o código de GPU do Doc (`mlx-swift_Cmlx.bundle`) e as licenças de terceiros. Não há mais versão Intel, porque o MLX só existe para Apple Silicon. O segundo gera `dist/HealthCheck-<versão>.dmg`: uma janela com o ícone do app, uma seta e a pasta Aplicativos, para instalar arrastando. O pacote local usa assinatura ad hoc e serve para teste nesta máquina. Para distribuir para outras pessoas, use o fluxo abaixo. Se o DMG local já existir, escolha outro nome de saída para preservá-lo.

No teste do pacote, confira se o app abre pelo Finder, se o Dock tem o ícone e se o painel da barra de menus aparece. Também vale comparar as telas de CPU e memória com o Monitor de Atividade. A ação explícita **Esvaziar Lixeira** usa o Finder e pode pedir autorização de Automação do macOS; não execute essa ação na máquina de uso diário para testar.

## O Doc

O modelo roda dentro do app, com MLX (`Sources/HealthCheck/Doc`). O instalador baixa uma revisão fixa do Hugging Face e confere tamanho e SHA-256 de cada arquivo; para trocar de modelo, atualize a lista em `DocModel.swift`. Os modelos ficam em `~/Library/Application Support/HealthCheck/Doc/models`. A variável `HEALTHCHECK_DOC_DIR` aponta para outra pasta, útil para ver a tela de instalação sem mexer na cópia de uso.

Para comparar respostas entre versões, passe uma lista JSON de perguntas. O comando só lê o Mac e imprime uma linha por resposta, com os tempos:

```sh
dist/HealthCheck.app/Contents/MacOS/HealthCheck --testar-doc perguntas.json
```

O teste do download de verdade (cerca de 1 GB) só roda quando pedido:

```sh
HEALTHCHECK_BAIXAR_EM=/tmp/doc-teste swift test --filter DocRealDownloadTests
```

## Publicar uma versão sem conta da Apple

É o jeito atual. Escreva a seção da versão no `CHANGELOG.md` e rode, com um número de build maior que o da versão anterior:

```sh
./scripts/package.sh 0.13.0 18
```

O script gera em `dist/releases/0.13.0/` o DMG, o `appcast.xml` assinado, as notas e o `SHA256SUMS`, e mostra o comando `gh release create` para publicar. Ele não publica nada sozinho. Os três arquivos têm de ir juntos na release, e ela não pode ser *pre-release*: os apps instalados leem `releases/latest/download/appcast.xml`.

### Chave das atualizações

O [Sparkle](https://sparkle-project.org/documentation/) só instala versões assinadas com a chave privada do projeto, que fica no Chaves da mantenedora, na conta `healthcheck`. A chave pública está em `distribution/Info.plist`. Guarde uma cópia da privada num lugar seguro, fora do repositório: sem ela, quem já instalou o app deixa de receber atualizações.

```sh
.build/artifacts/sparkle/Sparkle/bin/generate_keys --account healthcheck -x <arquivo-fora-do-repositório>
```

O app assinado só localmente ganha uma identidade nova a cada build, então o macOS pode pedir as permissões de novo depois de atualizar. Isso só se resolve com o Developer ID, abaixo.

## Preparar uma versão notarizada

A distribuição é direta, fora da Mac App Store. O monitoramento do HealthCheck depende de observar processos e portas do sistema e conversar com o Docker; este pacote não habilita o App Sandbox. A versão notarizada é assinada com Developer ID, com Hardened Runtime, e notarizada pela Apple.

1. Instale o certificado **Developer ID Application** com sua chave privada no Chaves do Mac. O identificador do pacote é `io.github.karolineks.healthcheck`; não troque, porque as preferências e as permissões dependem dele.
2. Crie um perfil do notarytool no Chaves. O comando abaixo pede as credenciais de forma interativa; não grave a senha em scripts nem no repositório.

   ```sh
   xcrun notarytool store-credentials healthcheck-notary
   security find-identity -v -p codesigning
   ```

3. Passe os valores reais. O script envia o DMG à Apple para notarização. Ele **não** publica uma release nem carrega arquivos para o GitHub.

   ```sh
   export HEALTHCHECK_BUNDLE_ID='<identificador-definitivo>'
   export DEVELOPER_ID_APPLICATION='<nome completo Developer ID Application: …>'
   export NOTARY_PROFILE='healthcheck-notary'
   ./scripts/release.sh 0.1.0 1
   ```

   O script assina o app, empacota e assina o DMG, espera a resposta da Apple, anexa o ticket ao DMG e verifica assinatura, ticket e Gatekeeper. Se passar, os arquivos de distribuição ficam em `dist/releases/0.1.0/`: publique `HealthCheck-0.1.0.dmg`, `appcast.xml` e `SHA256SUMS`. O JSON da submissão é para diagnóstico local. Se houver falha, o script indica onde deixou os arquivos de diagnóstico. Não distribua o resultado de uma execução que falhou.

4. Abra o DMG baixado em um Mac que não foi usado para compilar o app e arraste o HealthCheck para Aplicativos. Teste o lançamento, a instalação do Doc e as telas sem desligar o Gatekeeper. Se puder, inclua um Mac com 8 GB de memória, que usa o Doc leve.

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
