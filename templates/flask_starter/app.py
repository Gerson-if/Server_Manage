"""
App inicial gerada automaticamente pelo server-manager.

Este é apenas um ponto de partida para validar que Nginx, Gunicorn e SSL
estão funcionando corretamente. Substitua pelo código real do seu projeto
(ou simplesmente use a opção "Adicionar Projeto" com um repositório Git).
"""
import os

from flask import Flask, jsonify

app = Flask(__name__)


@app.get("/")
def index():
    return jsonify(
        status="ok",
        message="Servidor configurado com sucesso pelo server-manager.",
        project=os.environ.get("PROJECT_NAME", "desconhecido"),
    )


@app.get("/health")
def health():
    return jsonify(status="healthy"), 200


if __name__ == "__main__":
    app.run(host="127.0.0.1", port=int(os.environ.get("PORT", 5000)))
