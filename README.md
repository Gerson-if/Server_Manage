# server-manager

Gerenciador de hospedagem para VPS Ubuntu, com menu interativo, para instalar
o servidor uma única vez e depois adicionar quantos projetos Python (Flask)
forem necessários — cada um totalmente isolado (venv, processo, banco de
dados, usuário do sistema, arquivos e logs próprios).

## Requisitos

- Ubuntu Server 24.04 LTS (22.04 também deve funcionar; versões mais antigas não são garantidas).
- Acesso root (via `sudo`).
- Um domínio já apontando (ou que vá apontar) para o IP da VPS, para cada projeto que for hospedado.

Nada além de `bash` precisa estar pré-instalado — a opção **1 - Configurar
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

Rode `sudo server-manager` e siga o menu:

```
=========================================
        SERVER MANAGER
=========================================

1 - Configurar Servidor      (rodar uma única vez)
2 - Adicionar Projeto
3 - Atualizar Projeto
4 - Remover Projeto
5 - Reiniciar Projeto
6 - Ver Status dos Projetos
7 - Backup de Projeto
8 - Restaurar Backup
9 - Renovar SSL
0 - Sair
```

Rode a opção **1** primeiro (uma única vez por servidor). Depois disso, use a
opção **2** para cada novo projeto. As perguntas feitas são só o essencial —
nome, domínio, Git (sim/não), porta e modo de SSL. Todo o resto (venv,
instalação de dependências, build de front-end, banco de dados, migrations,
Nginx, systemd, SSL) é resolvido automaticamente, com detecção baseada no que
existir no repositório do projeto:

| Se existir...          | O que acontece automaticamente          |
|-------------------------|------------------------------------------|
| `requirements.txt`      | `pip install -r requirements.txt`         |
| `package.json`           | Node.js é instalado se preciso, `npm install`, e `npm run build` se houver esse script |
| `migrations/`           | `flask db upgrade`                        |
| `.env.example`           | copiado para `.env` (se ainda não existir)|
| `gunicorn.conf.py`       | usado no lugar do gerado automaticamente  |
| `wsgi.py` / `app.py`     | detectado como ponto de entrada do Gunicorn |

Se nada disso existir (projeto sem Git), uma app Flask mínima é gerada em
`app/` só para validar que Nginx/Gunicorn/SSL estão funcionando — substitua
pelo código real depois.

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

**Backup de Projeto** (opção 7) gera, dentro de `backups/` do próprio
projeto: um dump do PostgreSQL, um `.tar.gz` de `app/` + `uploads/`, e uma
cópia do `.env`. Mantém por padrão os 5 backups mais recentes de cada tipo.

Um backup de segurança é criado automaticamente antes de **Atualizar
Projeto** e antes de **Remover Projeto** — para poder reverter caso um `git
pull`/migration quebre algo.

**Restaurar Backup** (opção 8) lista os pontos de backup disponíveis para o
projeto escolhido e restaura banco + arquivos + `.env`, criando antes um
backup do estado atual (por segurança).

## SSL

Três modos, escolhidos ao adicionar o projeto:

- **Let's Encrypt**: emitido via Certbot. Requer que o domínio já esteja
  apontando para o IP da VPS (o script avisa se não estiver).
- **Autoassinado**: gerado localmente com `openssl`, válido por ~2 anos.
  Navegadores mostrarão aviso de segurança — útil para ambientes internos/teste.
- **Sem SSL**: só HTTP.

A opção **9 - Renovar SSL** renova todos os certificados Let's Encrypt de
uma vez (`certbot renew`), força a renovação de um domínio específico, ou
regenera um certificado autoassinado.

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
