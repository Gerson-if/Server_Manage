[Unit]
Description=Gunicorn - projeto ${PROJECT_NAME} (server-manager)
After=network.target postgresql.service

[Service]
Type=notify
User=${LINUX_USER}
Group=${LINUX_USER}
WorkingDirectory=${APP_DIR}
EnvironmentFile=${ENV_FILE}
ExecStart=${VENV_DIR}/bin/gunicorn -c ${GUNICORN_CONF} ${WSGI_ENTRYPOINT}
ExecReload=/bin/kill -s HUP $MAINPID
Restart=on-failure
RestartSec=3
TimeoutStopSec=10

# Isolamento adicional em nível de sistema operacional
NoNewPrivileges=true
PrivateTmp=true
ProtectSystem=full
ReadWritePaths=${PROJECT_DIR}

[Install]
WantedBy=multi-user.target
