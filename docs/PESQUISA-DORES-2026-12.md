# Pulso: dores que valem investigar

Busca exploratória em Reddit, Apple Community, MacRumors e Docker Forums.
Os relatos sugerem casos de uso, não medem prevalência.

1. **Quem tomou a porta?** [Conflito real na 3000](https://forums.docker.com/t/bind-for-0-0-0-0-3000-failed-port-is-already-allocated/143105). Mostrar PID, processo, protocolo e endereço de escuta. O número não identifica o serviço. Distinguir mapeamento de acesso comprovado ([Docker networking](https://docs.docker.com/desktop/features/networking/)).
2. **Cadê o espaço prometido?** [Contabilidade do APFS](https://www.reddit.com/r/applehelp/comments/1wne9xe/macosapfs_reports_923_gb_used_but_i_can_only/). Distinguir itens movidos, estimativa e delta no volume. Docker explica a diferença entre a alocação de Docker.raw e a recuperação ([FAQ](https://docs.docker.com/desktop/troubleshoot-and-support/faqs/macfaqs)).
3. **O que cresceu desde ontem?** [Disco enche de novo](https://discussions.apple.com/thread/256123762) e [lentidão sem CPU total alta](https://forums.macrumors.com/threads/unexplainable-lag.2493855/). O próximo diferencial é uma linha do tempo de mudanças de disco e pressão, com evidência comparável e um guia de investigação.
4. **Meu Mac descarregou dormindo?** [Discussão sobre descarga em repouso](https://discussions.apple.com/thread/255553884). Comparar a carga antes/depois; correlacionar despertares observados sem atribuir watts a um processo.
5. **O indicador na barra vira ruído.** [Comparativo de utilitários de barra](https://forums.macrumors.com/threads/menu-bar-monitoring-app-istat-menus-vs-stats.2342009/). Mostrar uma leitura prioritária. Widget de Mesa é outra superfície, com [orçamento de atualizações](https://developer.apple.com/documentation/widgetkit/keeping-a-widget-up-to-date/).

Priorizar “o que cresceu ontem”, “o que mudou antes da lentidão” e dreno
no repouso. O modelo no futuro pode explicar um achado, mas diagnóstico
e dados ficam no app. Não atribuir causas ou agir automaticamente.

## Concorrência: o que não vender como novidade

- [Monitor de Atividade: Energia](https://support.apple.com/en-hk/guide/activity-monitor/actmntr43697/10.14/mac/15.0) oferece impacto relativo por app, média de 12 h e indicação de quem impede repouso. [AlDente](https://apphousekitchen.com/aldente-overview/features/) já tem controle de carga, saúde e fluxo de energia.
- [Fotos da Apple](https://support.apple.com/guide/photos/remove-duplicates-pht5a3157c1d/mac) junta duplicatas na fototeca. [PhotoSweeper](https://apps.apple.com/us/app/photosweeper/id463362050?mt=12) já acha imagens parecidas. No Pulso, cópias exatas de uma pasta explícita são ferramenta de revisão, não o diferencial principal.
- [Pulse](https://apps.apple.com/us/app/pulse-cpu-system-monitor/id6758529153) já registra picos e processos; histórico bruto também não diferencia sozinho.
- [Pulso da Tinto Labs](https://tintolabs.com/pulso/) é um monitor nativo para Mac na mesma categoria. Não renomear sem decisão da Karol. Candidatos criativos: **Nexo de Bordo**, **Rastro de Bordo**, **Vistalume**. Ainda não há confirmação de marca, domínio ou disponibilidade comercial.

## Aposta de diferenciação

**Testar uma mudança.** Dado um sinal real, o app sugere um teste
reversível. Compara duas janelas e, se a pessoa quiser, uma terceira ao
voltar à condição original. Mostra o que de fato mudou, quando a comparação
não é conclusiva e o que não dá para atribuir a um app. Bateria é o
primeiro caso; armazenamento e Docker podem usar o mesmo modelo com um
recibo sem confundir estimativa, itens movidos e bytes livres observados.
Não é uma alegação de exclusividade global.

Shortlist final deste ciclo: **EntreSinais** (minha escolha; cruza sinais
antes de sugerir uma causa), **Nexo de Bordo** (diagnóstico guiado) e
**Rastro de Bordo** (foco em histórico). Tagline sugerida:
“Descobre o que mudou no teu Mac.” Nenhum nome foi aplicado e a busca
preliminar não substitui conferir marca e domínio antes de publicar.
