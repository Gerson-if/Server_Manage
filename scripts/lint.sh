#!/usr/bin/env bash
# =============================================================================
# scripts/lint.sh — checagem de sintaxe e boas práticas de todos os módulos
# =============================================================================
# Uso: ./scripts/lint.sh
# Roda `bash -n` (sintaxe) em todos os arquivos .sh do projeto e, se
# `shellcheck` estiver disponível, roda ele também. Sai com código != 0 se
# algo falhar — útil para rodar antes de distribuir uma nova versão.
set -uo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
fail=0

echo "== bash -n (sintaxe) =="
while IFS= read -r -d '' f; do
    if bash -n "$f" 2>/tmp/lint_err; then
        echo "  OK   $f"
    else
        echo "  FAIL $f"
        sed 's/^/       /' /tmp/lint_err
        fail=1
    fi
done < <(find "$ROOT_DIR" -name '*.sh' -print0)
rm -f /tmp/lint_err

echo
if command -v shellcheck >/dev/null 2>&1; then
    # --severity=warning: mostra tudo, mas só reprova o lint em warning/error
    # para cima. Achados "info"/"style" (ex.: o guard de source-vs-exec no
    # topo de cada lib, que o shellcheck não consegue provar inofensivo)
    # continuam visíveis, sem barrar uma entrega boa.
    echo "== shellcheck =="
    while IFS= read -r -d '' f; do
        if shellcheck -x --severity=warning "$f"; then
            echo "  OK   $f"
        else
            fail=1
        fi
    done < <(find "$ROOT_DIR" -name '*.sh' -print0)
else
    echo "shellcheck não está instalado — pulando (instale com: apt-get install -y shellcheck)."
fi

echo
if [[ $fail -eq 0 ]]; then
    echo "Tudo certo."
else
    echo "Foram encontrados problemas — veja acima." >&2
fi
exit $fail
