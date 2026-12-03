# Hipótese de produto: Destravar o Mac

Não é outro painel nem um limpador genérico. A primeira tarefa é ajudar
uma pessoa a retomar uma atualização, instalação ou exportação que o Mac
recusou por falta de espaço, sem mandar apagar arquivos importantes.

Demo: a pessoa diz quanto falta (número da mensagem do app, sem estimar
se não souber), vê um roteiro ordenado por baixo risco, abre a ação nativa
e mede o espaço livre de novo. Distinguir contagem de tamanhos, variação
do volume e o resultado da tarefa; só a pessoa pode confirmar que conseguiu
terminá-la. Se nada seguro for confirmado, dizer isso em vez de limpar às
cegas. Exemplo hipotético: faltam 12 GB; depois de uma ação nativa a
medição aumentou 13 GB; tentar a exportação novamente.

## Primeiro recorte

1. Abertura: “O Mac disse que não tem espaço” e alvo opcional.
2. Medir o volume correto e separar espaço livre de disponível/purgável.
3. Mostrar poucos caminhos verificáveis. Abrir no Finder ou em Ajustes,
   sem senha de administrador por padrão. Para conteúdo no iCloud, só
   sugerir “Remover Download” quando a cópia remota estiver confirmada;
   nunca confundir com Mover para a Lixeira. Se o estado não puder ser
   verificado, mostrar como checagem manual, não como ganho certo.
4. Confirmar o delta observado e parar quando o alvo for alcançado;
   não prometer que bytes previstos aparecem na hora.
5. Nada de CPU, bateria, portas, Docker, IA, esvaziar Lixeira, apagar
   snapshots ou limpar em lote no caminho principal. Ferramentas existentes
   permanecem no app, fora da promessa de aquisição.

## Por que testar

- [Relato com 95 GB de Dados do Sistema e receio de apagar algo](https://www.reddit.com/r/macbook/comments/1y8cdhi/my_mac_has_95gb_of_system_data_is_this_normal_and/)
- [Atualização bloqueada e espaço APFS difícil de explicar](https://forums.macrumors.com/threads/need-help-diagnosing-unusual-macos-apfs-storage-usage.2491088/)
- [Apple confirma a falta de espaço como bloqueio para instalar ou copiar](https://support.apple.com/en-ie/102624)
- Concorrentes já cobrem partes importantes: [DaisyDisk, espaço oculto](https://daisydiskapp.com/manual/4/en/Topics/HiddenSpace.html), [CleanMyMac, limpeza guiada](https://macpaw.com/support/cleanmymac/knowledgebase/smart-care), [DiskFox, o que mudou](https://diskfox.app/mac-storage-tracker).
- Discussões são sinais qualitativos, não comprovam prevalência nem
  exclusividade. O ganho possível está no fluxo completo, não no recurso isolado.

## Critério de corte

Recrutar dez proprietários de Mac não devs que enfrentaram o erro
recentemente. Comparar com Finder/Ajustes em cenários replicáveis, com
ordem alternada: ao menos 7/10 chegam a um plano seguro e explicável em
até cinco minutos; quando existe uma opção segura no cenário, pelo menos
cinco recuperam espaço mensurável; nenhum original é alterado. Medir
tempo vs. o controle. Se o Finder resolver tão rápido ou os candidatos
úteis forem raros, não ampliar para virar outro limpador.
