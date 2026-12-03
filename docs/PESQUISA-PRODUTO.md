# Pulso: pesquisa de produto e primeira aposta

Leitura qualitativa de relatos públicos e produtos. A ordem abaixo mede oportunidade para o Pulso (recorrência observada, clareza da ação seguinte e encaixe técnico), não prevalência na população de usuários de Mac.

| Dor | O que já existe | Oportunidade para o Pulso |
| --- | --- | --- |
| O disco enche e “Dados do Sistema” não diz de onde veio o uso | [Ajustes de armazenamento da Apple](https://support.apple.com/guide/mac-help/change-storage-settings-mchl3d437fbc/mac), [CleanUai do PrimoDev](https://apps.oprimo.dev/en/cleanuai/), [DiskFox](https://diskfox.app/mac-storage-tracker) | Explicar um incidente com dados locais e uma ação reversível. [Relato](https://discussions.apple.com/thread/256009926). |
| A lentidão some antes que alguém entenda o que aconteceu | [Monitor de Atividade](https://support.apple.com/en-au/guide/activity-monitor/-actmntr1004/mac), [WhySlow](https://whyslow.app/), [I Know My Mac](https://iknowmymac.com/features/timeline) | Correlacionar sinais, sem apresentar coincidência como causa. RAM usada sozinha não é diagnóstico. |
| Arquivos na nuvem aparecem no Finder, mas não baixam ou não liberam espaço | [Estados do iCloud Drive no Finder](https://support.apple.com/en-lamr/guide/mac-help/mchlc994344b/mac), [relatos nos fóruns da Apple](https://developer.apple.com/forums/thread/651829) | Distinguir arquivo local de item só na nuvem e falha de sincronização, sem mover ou apagar arquivos automaticamente. |
| O Mac perde bateria de madrugada | [Orientação da Apple sobre repouso](https://support.apple.com/en-gw/guide/mac-help/-mchlp2995/mac), [relato](https://discussions.apple.com/thread/255553884) | Investigar em fase posterior: os sinais variam com hardware, periféricos e modo de repouso. |

## Primeiro recorte: Raio-X de espaço

**Pergunta:** “Pra onde foi meu espaço e o que posso fazer sem perder dados?”

- Mostrar espaço livre medido e espaço disponibilizável pelo macOS separadamente.
- No caso Docker, distinguir tamanho realmente alocado do disco virtual, espaço recuperável calculado pelo motor e volumes com dados. Se o motor não responder, mostrar “não foi possível medir o recuperável”. Não afirmar que o Docker causou a falha só porque as leituras coincidem. [Docker Desktop para Mac](https://docs.docker.com/desktop/troubleshoot-and-support/faqs/macfaqs/).
- A próxima ação abre uma revisão, não dispara limpeza. Preferir Lixeira para arquivos locais revisados. Nunca sugerir volume de banco como cache.
- Após ação confirmada, medir de novo e mostrar o que mudou, sem prometer liberação imediata.

**Público inicial:** devs com Docker/Xcode. Depois testar com criadores com exports pesados e usuários com arquivos no iCloud. O apelo do PrimoDev aqui é resolver uma tarefa inteira com feedback claro; não copiar a tela ou o mapa do CleanUai.

**Validação de descoberta:** mostrar a primeira tela a cinco pessoas do público inicial. Pedir que expliquem o que foi medido e escolham uma ação que preserve dados em até um minuto. Registrar confusão entre ocupado/recuperável, abandono e falso diagnóstico antes de ampliar escopo.

**Prime:** validar histórico de incidentes e alertas opt-in como valor recorrente. Diagnóstico básico e revisão segura não ficam atrás de pagamento. O monitoramento básico não deve depender de Acesso Total ao Disco.
