# server-manager

Gerenciador de hospedagem para VPS Ubuntu, com menu interativo, para instalar
o servidor uma única vez e depois adicionar quantos projetos Python (Flask)
forem necessários — cada um totalmente isolado (venv, processo, banco de
dados, usuário do sistema, arquivos e logs próprios).

## Requisitos

- Ubuntu Server 24.04 LTS (22.04 também deve funcionar; versões mais antigas não são garantidas).
- Acesso root (via `sudo`).
- Um domínio apontando para o IP da VPS **ou** simplesmente o(s) IP(s) da
  própria VPS/VM — cada projeto escolhe um dos dois na hora de ser criado.

Nada além de `bash` precisa estar pré-instalado — **Servidor → Configurar
Servidor** instala tudo o resto (Python, PostgreSQL, Nginx, Certbot, etc.).

## Instalação

```bash
# copie/extraia este projeto na VPS, depois:
sudo ./install.sh
```

Isso instala o projeto em `/opt/server-manager` e cria o comando
`server-manager` em `/usr/local/bin`. A partir daí:

```bash
sudo server-manager
```

O `install.sh` é opcional — também funciona rodar direto da pasta com
`sudo ./server-manager.sh`.

## Uso

Rode `sudo server-manager` e siga o menu (o cabeçalho mostra a versão
instalada, se o servidor já foi configurado e quantos projetos existem).

O menu tem duas camadas, para não virar uma lista gigante de opções: a tela
inicial só mostra categorias, e cada categoria abre sua própria tela com as
ações de fato:

```
╔═════════════════════════════════════════╗
║             SERVER MANAGER              ║
╚═════════════════════════════════════════╝
v1.7.0  •  servidor configurado  •  2 projeto(s) hospedado(s)

Menu principal
  1) Servidor
  2) Projetos
  3) Manutenção
  4) Logs e Diagnóstico
  0) Cancelar
```

Por exemplo, escolhendo **2) Projetos**:

```
Projetos — o que deseja fazer?
  1) Adicionar Projeto
  2) Atualizar Projeto
  3) Remover Projeto
  4) Reiniciar Projeto
  5) Ver Status dos Projetos
  0) Cancelar
```

Essa mesma convenção vale dentro de QUALQUER pergunta de texto do menu, não
só nas telas de navegação: digite **0** a qualquer momento para cancelar a
operação atual e voltar (mesma tecla de "0) Cancelar"). Isso interrompe só
aquele assistente (ex.: "Adicionar Projeto") — nunca é preciso fechar o
terminal/script no meio de uma configuração. Se algo já tiver sido criado em
disco até o momento do cancelamento (usuário Linux, banco de dados,
diretórios...), o próprio script desfaz automaticamente antes de voltar.

Todo assistente com várias perguntas (Configurar Servidor, Adicionar/
Atualizar/Remover Projeto, Backup, Restaurar) começa com um lembrete rápido
de como interagir, e cada pergunta aparece sempre na sua própria linha,
separada da linha onde você digita a resposta — para nunca ficar em dúvida
sobre o que fazer a seguir:

```
Nome do projeto [padrão: digitalpromo]
Digite e pressione Enter (0 cancela):
```

Esse aviso ("Digite e pressione Enter...") agora é sempre exibido, em
qualquer terminal/cliente SSH — antes, em alguns terminais o texto do aviso
podia ficar invisível (a pergunta aparecia, mas não o "o que fazer agora"),
dando a impressão de que o script tinha travado esperando algo sem dizer o
quê. Isso foi corrigido trocando a forma como o aviso é exibido internamente,
e foi confirmado testando em um terminal real que reproduzia o problema.

(Em terminais sem suporte a UTF-8 o menu cai automaticamente para bordas em ASCII.)

### Cancelar no meio da criação de um projeto (Ctrl+C)

Se você apertar **Ctrl+C** no meio de "Adicionar Projeto" — por exemplo,
durante a instalação do ambiente Python, achando que está travado ou
demorando demais — o script agora percebe a interrupção e desfaz
automaticamente tudo o que já tinha sido criado até aquele momento (usuário
Linux, pasta do projeto, banco de dados, o que já existisse), em vez de
deixar um projeto pela metade no servidor. Uma mensagem confirma o que foi
desfeito antes de voltar ao menu.

Prefira sempre cancelar pela própria pergunta (digitando **0** e Enter)
quando possível — é mais previsível. O Ctrl+C agora é só uma rede de
segurança para quando isso não é possível (ex.: no meio de uma etapa que já
está rodando, como a instalação de dependências).

Etapas mais demoradas (instalação do ambiente Python, `npm install`) agora
avisam antecipadamente que podem levar alguns segundos a minutos dependendo
do tamanho do projeto e da velocidade da rede, para não parecer que travou.

Rode **Servidor → Configurar Servidor** primeiro (uma única vez por
servidor). Depois disso, use **Projetos → Adicionar Projeto** para cada novo
projeto. As perguntas feitas são só o essencial e em uma ordem pensada pra
exigir o mínimo de decisões: primeiro como o projeto vai ser acessado
(domínio ou IP), depois o nome do projeto (já vem sugerido automaticamente,
editável — e assim que você confirma o nome, o script já mostra a pasta
exata onde o código vai ficar), de onde vem o código, porta e modo de SSL.

### De onde vem o código do projeto

Essa pergunta é explícita — não é mais um simples "usar Git? sim/não":

```
De onde vem o código do seu projeto?
  1) Baixar e instalar direto de um repositório Git (GitHub, GitLab, Bitbucket...)
  2) Deixar uma app de exemplo por enquanto (envio meus arquivos depois)
  0) Cancelar
```

- **Opção 1**: cole o link do SEU repositório (o do seu projeto de
  preferência) e a branch. Logo em seguida o script pergunta se **esse
  projeto já tem seu próprio instalador/deploy** (comum em projetos que já
  têm uma pasta `deploy/` com `install.sh`/`update.sh` próprios, que
  configuram sozinhos venv, banco, systemd, Nginx e SSL):

  - **Sim, tem instalador próprio** (padrão, recomendado quando for o caso):
    o server-manager só cria o usuário Linux e a pasta do projeto e clona o
    código ali dentro — **e para por aí**. Nenhum venv, banco de dados,
    systemd, Nginx ou SSL é configurado automaticamente, justamente para não
    competir com o que o instalador do próprio projeto vai fazer sozinho (é
    exatamente isso que causava sites "pela metade" antes: o server-manager
    configurava um Nginx/systemd, e o instalador do projeto configurava
    OUTRO Nginx/systemd para o mesmo domínio, e os dois brigavam). Depois de
    criada a pasta, é só entrar nela (como o usuário dedicado do projeto) e
    rodar o instalador do próprio projeto normalmente.
  - **Não, quero que o server-manager configure tudo**: mantém o
    comportamento completo de sempre — instala dependências e configura
    tudo sozinho, com detecção baseada no que existir no repositório:

    | Se existir...          | O que acontece automaticamente          |
    |-------------------------|------------------------------------------|
    | `requirements.txt`      | `pip install -r requirements.txt`         |
    | `package.json`           | Node.js é instalado se preciso, `npm install`, e `npm run build` se houver esse script |
    | `migrations/`           | `flask db upgrade`                        |
    | `.env.example`           | copiado para `.env` (se ainda não existir)|
    | `gunicorn.conf.py`       | usado no lugar do gerado automaticamente  |
    | `wsgi.py` / `app.py`     | detectado como ponto de entrada do Gunicorn |

  Quando o projeto usa instalador próprio, **Atualizar Projeto** e
  **Reiniciar Projeto** avisam disso e não tentam mexer num serviço systemd
  que o server-manager nunca criou — use as ferramentas do próprio projeto
  (`update.sh`, `restart` do serviço dele, etc.) para isso. **Remover
  Projeto** também só desfaz o que o server-manager criou (usuário Linux e a
  pasta em `/srv/projects`); se o instalador do projeto criou algo fora
  dali, use o desinstalador dele para limpar aquilo.

- **Opção 2** (app de exemplo): uma app Flask mínima é gerada na pasta do
  projeto só para validar que Nginx/Gunicorn/SSL estão funcionando — nesse
  caso o server-manager sempre configura tudo automaticamente (venv,
  banco, systemd, Nginx, SSL), já que é um projeto gerado por ele mesmo,
  sem instalador próprio. Depois, é só enviar seus próprios arquivos para
  essa mesma pasta (por SFTP/SCP) e rodar **Projetos → Reiniciar Projeto**
  — o caminho exato da pasta é mostrado ao final da criação e sempre que
  você quiser em **Projetos → Ver Status dos Projetos → "ver detalhes de um
  projeto"**.

### Onde fica cada projeto

Ao final de "Adicionar Projeto" (e a qualquer momento depois, em **Ver
Status dos Projetos**, respondendo "sim" para ver detalhes de um projeto),
o script mostra os caminhos completos: pasta do código, ambiente virtual,
logs, arquivo `.env`, arquivo de configuração, vhost do Nginx e o nome do
serviço systemd — para nunca ficar na dúvida de onde uma configuração está.

### Repositórios privados no Git

Se o repositório exigir usuário/senha ou chave SSH, configure o acesso
**antes** de rodar "Adicionar Projeto" (ex.: uma chave SSH sem senha já
autorizada no GitHub/GitLab, ou um token de acesso embutido na própria URL
`https://usuario:token@github.com/...`). O assistente nunca vai ficar
esperando você digitar uma senha no meio do processo — se a credencial não
estiver configurada, a etapa de Git falha rápido com uma mensagem clara, em
vez de parecer travada sem explicação.

### Domínio ou IP — apontamento correto automaticamente

Ao adicionar um projeto, a primeira pergunta é **como ele vai ser acessado**:

- **Por um domínio**: o script confere se o domínio já resolve para algum
  dos IPs configurados nesta VPS/VM (detectados diretamente das interfaces
  de rede, sem depender de nenhum serviço externo) — inclusive **IPs
  adicionais/flutuantes** que o provedor tenha atribuído à máquina. Se o
  domínio ainda apontar para outro lugar, o script avisa antes de emitir SSL.
- **Pelo IP da VPS/VM**: útil para testes ou quando ainda não há domínio. O
  script lista os IPs detectados nesta máquina para escolher (ou permite
  digitar um manualmente, para o caso de IP elástico/NAT que não aparece na
  interface local). Nesse modo, Let's Encrypt não é oferecido (não é possível
  emitir certificado público para um IP puro) — só autoassinado ou sem SSL.

Isso evita o erro comum de configurar o Nginx/SSL apontando para o IP
errado quando o servidor tem mais de um endereço.

**Fixar o projeto num IP específico (VPS/VM com vários IPs):** quando a
máquina tem mais de um IP configurado, o script pode fazer o Nginx deste
projeto escutar SÓ nesse endereço, em vez de todas as interfaces —
isolamento útil se cada IP fixo da VPS deve responder por um projeto
diferente:

- No modo **IP**, se você escolher um dos IPs detectados na lista (não o
  "Outro, digitar manualmente"), o script já fixa automaticamente o Nginx
  nesse endereço — nenhuma pergunta extra.
- No modo **domínio**, se a VPS tiver mais de um IP, o script pergunta
  (opcional, padrão "não") se você quer fixar este projeto em um dos IPs
  detectados.

Só é oferecido fixar em IPs **detectados de verdade** numa interface de
rede local — nunca num IP digitado manualmente, porque IPs elásticos/NAT de
alguns provedores não existem na interface do sistema operacional, e o
Nginx não consegue escutar num endereço que a máquina não possui de fato
(o `nginx -t` acusaria erro de bind).

## O que fica instalado na VPS

```
/srv/projects/<projeto>/
  app/            # código da aplicação
  venv/           # virtualenv exclusivo deste projeto
  uploads/        # uploads da aplicação
  logs/           # logs do Gunicorn e do Nginx
  backups/        # dumps de banco, tar de arquivos, cópias do .env
  .env            # variáveis de runtime da app (DATABASE_URL, SECRET_KEY...)
  .project.conf   # metadados usados pelo próprio server-manager

/etc/nginx/sites-available/<projeto>.conf
/etc/systemd/system/proj-<projeto>.service
/etc/ssl/projects/<projeto>/            # certificado autoassinado, se aplicável
/etc/logrotate.d/proj-<projeto>
/var/log/server-manager/server-manager.log   # log de tudo que o script fez
```

Cada projeto roda como um usuário Linux dedicado (`proj_<projeto>`), sem
shell de login, dono apenas da própria pasta — além do venv, processo
Gunicorn, banco e usuário PostgreSQL próprios. Nada é compartilhado entre
projetos.

## Estrutura deste repositório

```
server-manager.sh   # ponto de entrada — carrega lib/ e mostra o menu
install.sh           # instalador opcional (/opt + symlink)
lib/                  # toda a lógica, um módulo por responsabilidade
templates/            # templates do Nginx, systemd, Gunicorn, logrotate e a app Flask inicial
scripts/lint.sh       # bash -n + shellcheck em todos os módulos
```

Veja os comentários no topo de cada arquivo em `lib/` para entender a
responsabilidade de cada módulo.

## Backup e restauração

**Manutenção → Backup de Projeto** gera, dentro de `backups/` do próprio
projeto: um dump do PostgreSQL, um `.tar.gz` de `app/` + `uploads/`, e uma
cópia do `.env`. Mantém por padrão os 5 backups mais recentes de cada tipo.

Um backup de segurança é criado automaticamente antes de **Atualizar
Projeto** e antes de **Remover Projeto** — para poder reverter caso um `git
pull`/migration quebre algo.

**Manutenção → Restaurar Backup** lista os pontos de backup disponíveis
para o projeto escolhido e restaura banco + arquivos + `.env`, criando
antes um backup do estado atual (por segurança).

## SSL

Três modos, escolhidos ao adicionar o projeto:

- **Let's Encrypt**: emitido via Certbot. Requer que o domínio já esteja
  apontando para o IP da VPS (o script avisa se não estiver).
- **Autoassinado**: gerado localmente com `openssl`, válido por ~2 anos.
  Navegadores mostrarão aviso de segurança — útil para ambientes internos/teste.
- **Sem SSL**: só HTTP.

**Manutenção → Renovar SSL** renova todos os certificados Let's Encrypt de
uma vez (`certbot renew`), força a renovação de um domínio específico, ou
regenera um certificado autoassinado.

## Atualizando o próprio Server Manager

**Servidor → Atualizar o Server Manager** verifica se há uma versão mais
nova no GitHub e, se houver, mostra a lista de novidades e aplica a
atualização com um clique — sem afetar em nada os projetos já hospedados
(eles vivem em `/srv/projects`, uma pasta totalmente separada da instalação
do server-manager).

- Se a instalação foi feita via `git clone`, a atualização é imediata.
- Se foi feita a partir de um `.tar.gz` (sem Git), a primeira vez que você
  usar essa opção ela oferece "adotar" o Git automaticamente, para as
  próximas atualizações ficarem tão simples quanto essa.
- Antes de aplicar, o script sempre confirma com você e avisa que qualquer
  alteração manual feita nos arquivos do server-manager será substituída.
- Depois de baixar uma atualização, o script roda uma checagem de sintaxe
  antes de confirmar — se algo vier quebrado do repositório, a atualização é
  revertida automaticamente e nada é aplicado.

## Logs e diagnóstico

**Logs e Diagnóstico** (categoria própria no menu principal) ajuda a
investigar problemas sem precisar decorar caminhos de arquivo:

- **Log geral do server-manager**: últimas ações registradas por qualquer
  operação do menu (`/var/log/server-manager/server-manager.log`).
- **Só avisos/erros**: o mesmo log, filtrado para mostrar só o que precisa
  de atenção.
- **Logs de um projeto**: acesso rápido ao Gunicorn (erro/acesso), Nginx
  (erro/acesso) e ao `journalctl` do serviço systemd de um projeto
  específico.
- **Gerar pacote de diagnóstico (.tar.gz)**: empacota logs recentes,
  metadados dos projetos (`.project.conf`) e informações do sistema
  (versões, disco, memória, `nginx -t`) num único arquivo, pronto para
  compartilhar ao pedir ajuda. **O arquivo `.env` de cada projeto nunca é
  incluído** — é lá que ficam `DATABASE_URL` (com senha) e `SECRET_KEY`.

## Segurança e confiabilidade

- `Configurar Servidor` é idempotente — pode rodar de novo para checar/corrigir
  componentes sem quebrar o que já existe.
- Etapas críticas da configuração do servidor (Python, PostgreSQL, Nginx...)
  abortam a instalação com uma mensagem clara se falharem; etapas opcionais
  (Certbot, UFW) apenas avisam.
- Toda ação destrutiva (remover projeto, restaurar backup) pede confirmação
  explícita — remover projeto exige digitar o nome do projeto.
- Configurações do Nginx são validadas (`nginx -t`) antes de qualquer reload.
- Tudo o que o script faz é registrado em `/var/log/server-manager/server-manager.log`.

## Testando antes de produção

Recomendado: rode primeiro numa VPS de teste descartável antes de usar em
produção. `scripts/lint.sh` roda uma checagem de sintaxe (e `shellcheck`, se
instalado) em todos os módulos — vale rodar após qualquer alteração no código.

## Licença

Distribuído sob a licença MIT — veja o arquivo [LICENSE](LICENSE).
