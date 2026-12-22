# O que mudou

Todas as mudanças que quem usa o HealthCheck percebe, da versão mais nova para a mais antiga. As versões seguem o [SemVer](https://semver.org/lang/pt-BR/).

## [0.13.0]

### Novo

- **Doc dentro do app**: clica em Instalar na tela Doc e o app baixa o modelo de IA. Roda só no teu Mac, com um modelo leve para Macs de 8 GB e um completo para os demais.
- **O Doc confere o resultado**: depois de cada ação, ele mede de novo e conta o que mudou.
- **O que mudou no disco**: a Visão geral e o Raio-X mostram o que cresceu e o que diminuiu desde ontem e na última semana.
- **Atualização automática**: o HealthCheck procura versões novas uma vez por dia e instala quando tu sair do app. Dá para desligar nos Ajustes.

### Corrigido

- Esvaziar a Lixeira funciona mesmo sem Acesso Total ao Disco. Antes o app lia a Lixeira como vazia e não fazia nada.
- Processos do sistema aparecem na lista, e cada app soma todas as suas partes.
- Medidas de CPU, disco, bateria e sono descartam leituras inválidas.
- A limpeza do Docker mexe só no que tu viu e confirmou.
- A busca de fotos iguais ignora cópias que não ocupam espaço.
- O próprio HealthCheck gasta bem menos processador.

### Mudou

- Agora só para Macs com Apple Silicon (M1 ou mais novo).
- Quem vem da 0.12 precisa baixar esta versão à mão uma vez. Preferências e histórico vêm junto. O macOS pede de novo as permissões, e o widget de mesa precisa ser adicionado outra vez.
