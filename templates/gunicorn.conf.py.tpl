# Gerado automaticamente pelo server-manager para o projeto: ${PROJECT_NAME}
# Este arquivo só é criado quando o projeto NÃO possui seu próprio
# gunicorn.conf.py. Se você criar um no seu repositório, ele passa a ser
# usado no lugar deste na próxima atualização/reinício.

bind = "127.0.0.1:${PORT}"
workers = 3
threads = 2
timeout = 60
graceful_timeout = 30
keepalive = 5

accesslog = "${LOG_DIR}/gunicorn-access.log"
errorlog = "${LOG_DIR}/gunicorn-error.log"
loglevel = "info"

pidfile = "${PROJECT_DIR}/gunicorn.pid"
