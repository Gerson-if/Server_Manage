# Gerado automaticamente pelo server-manager para o projeto: ${PROJECT_NAME}
# Não edite manualmente — use o menu "Adicionar/Atualizar Projeto" para mudanças.
# (Se o modo SSL for Let's Encrypt, o Certbot reescreve este arquivo adicionando
# o bloco :443 e o redirect automático na primeira emissão do certificado.)

server {
    listen 80;
    listen [::]:80;
    server_name ${DOMAIN} www.${DOMAIN};

    access_log ${LOG_DIR}/nginx-access.log;
    error_log  ${LOG_DIR}/nginx-error.log;

    client_max_body_size 25m;

    location / {
        proxy_pass http://127.0.0.1:${PORT};
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto $scheme;
        proxy_redirect off;
        proxy_read_timeout 60s;
    }

    location /static/ {
        alias ${APP_DIR}/static/;
        access_log off;
        expires 7d;
    }
}
