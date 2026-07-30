#!/usr/bin/env bash
# =============================================================================
# lib/selfupdate.sh — Opção 10: Atualizar o Server Manager
# =============================================================================
# Mantém o PRÓPRIO server-manager (este projeto) atualizado a partir do
# GitHub, sem afetar em nada os projetos hospedados em /srv/projects (que
# vivem num diretório totalmente separado deste). Funciona via Git: se a
# instalação ainda não for um repositório Git (ex.: foi instalada a partir
# de um .tar.gz), oferece "adotar" o Git na primeira vez.
if [[ -n "${SM_SELFUPDATE_LOADED:-}" ]]; then
    return 0 2>/dev/null || exit 0
fi
SM_SELFUPDATE_LOADED=1

SM_REPO_URL="${SM_REPO_URL:-https://github.com/Gerson-if/Server_Manage.git}"
SM_REPO_BRANCH="${SM_REPO_BRANCH:-main}"

_update_is_git_repo() {
    [[ -d "${SM_ROOT_DIR}/.git" ]]
}

# evita o erro "detected dubious ownership" do Git quando o dono do
# diretório não bate exatamente com o usuário atual (comum após um `cp -a`).
_update_git() {
    git config --global --add safe.directory "$SM_ROOT_DIR" 2>/dev/null || true
    git -C "$SM_ROOT_DIR" "$@"
}

_update_local_commit() {
    _update_is_git_repo && _update_git rev-parse HEAD 2>/dev/null
}

# _update_remote_commit: só faz uma chamada de rede leve (ls-remote), sem
# clonar nada. Retorna vazio (e código != 0) se não conseguir alcançar o GitHub.
_update_remote_commit() {
    git ls-remote "$SM_REPO_URL" "refs/heads/${SM_REPO_BRANCH}" 2>/dev/null | awk '{print $1}'
}

_update_current_version() {
    cat "${SM_ROOT_DIR}/VERSION" 2>/dev/null || echo "desconhecida"
}

# _update_adopt_git: transforma uma instalação "solta" (tarball) numa cópia
# rastreada pelo Git, sincronizada com o repositório oficial. É destrutivo
# apenas para os arquivos do PRÓPRIO server-manager — nunca toca /srv/projects.
_update_adopt_git() {
    print_warn "Esta instalação ainda não é um repositório Git."
    print_dim "Isso é comum se ela foi instalada a partir de um .tar.gz em vez de 'git clone'."
    confirm_yes_no "Configurar atualização automática via Git agora (sincroniza com ${SM_REPO_URL})?" "S" || return 1

    _update_git init -q || return 1
    _update_git remote add origin "$SM_REPO_URL" 2>/dev/null || _update_git remote set-url origin "$SM_REPO_URL"
    add_step "Baixando referência do repositório" _update_git fetch origin "$SM_REPO_BRANCH" --depth=1 || return 1
    add_step "Sincronizando arquivos com o repositório" _update_git checkout -f -B "$SM_REPO_BRANCH" "origin/${SM_REPO_BRANCH}" || return 1
    print_ok "Instalação agora está rastreada pelo Git (branch ${SM_REPO_BRANCH})."
}

# _update_sanity_check: roda `bash -n` em todo mundo antes de confirmar que a
# atualização deu certo — protege contra baixar um commit quebrado.
_update_sanity_check() {
    local f
    while IFS= read -r -d '' f; do
        bash -n "$f" || return 1
    done < <(find "$SM_ROOT_DIR" -name '*.sh' -print0)
    return 0
}

# check_script_update: só relata, não aplica nada — usado no início da opção 10.
check_script_update() {
    print_dim "Versão instalada: $(_update_current_version)"
    if _update_is_git_repo; then
        print_dim "Commit atual: $(_update_local_commit | cut -c1-10)"
    else
        print_dim "Esta instalação não está rastreada pelo Git ainda."
    fi
}

update_script() {
    print_header "ATUALIZAR O SERVER MANAGER"
    check_script_update
    echo

    if ! _update_is_git_repo; then
        _update_adopt_git || { print_warn "Atualização cancelada."; return 1; }
    fi

    local local_head remote_head
    local_head="$(_update_local_commit)"

    print_step "Consultando o GitHub..."
    remote_head="$(_update_remote_commit)"
    if [[ -z "$remote_head" ]]; then
        print_err "Não foi possível consultar ${SM_REPO_URL} (sem internet ou repositório inacessível)."
        return 1
    fi

    if [[ "$local_head" == "$remote_head" ]]; then
        print_ok "Você já está na versão mais recente."
        return 0
    fi

    print_info "Há uma atualização disponível."
    _update_git fetch origin "$SM_REPO_BRANCH" -q 2>/dev/null || true
    local changelog
    changelog="$(_update_git log --oneline "HEAD..origin/${SM_REPO_BRANCH}" 2>/dev/null)"
    if [[ -n "$changelog" ]]; then
        echo
        print_step "Novidades:"
        echo "$changelog" | sed 's/^/    /'
        echo
    fi

    print_warn "Isso vai sincronizar os arquivos do server-manager com a versão mais recente do GitHub."
    print_warn "Qualquer alteração manual feita nesses arquivos será perdida (seus projetos em /srv/projects NÃO são afetados)."
    confirm_yes_no "Aplicar a atualização agora?" "S" || { print_warn "Atualização cancelada."; return 0; }

    add_step "Baixando a nova versão" _update_git fetch origin "$SM_REPO_BRANCH" || return 1
    add_step "Aplicando a atualização" _update_git reset --hard "origin/${SM_REPO_BRANCH}" || return 1

    if ! _update_sanity_check; then
        print_err "A versão baixada não passou na checagem de sintaxe — revertendo para a versão anterior."
        _update_git reset --hard "$local_head" >/dev/null 2>&1
        log_action_user "ERROR" "Autoatualização falhou na checagem de sintaxe — revertida."
        return 1
    fi

    chmod +x "${SM_ROOT_DIR}/server-manager.sh" "${SM_ROOT_DIR}/install.sh" "${SM_ROOT_DIR}/scripts/"*.sh 2>/dev/null || true

    print_ok "Server Manager atualizado com sucesso para a versão $(_update_current_version)."
    log_action_user "OK" "Server Manager autoatualizado de ${local_head:-<sem git>} para $(_update_local_commit)."

    if confirm_yes_no "Reiniciar o server-manager agora para usar a nova versão?" "S"; then
        release_lock 2>/dev/null || true
        exec "${SM_ROOT_DIR}/server-manager.sh"
    else
        print_info "Reinicie manualmente quando puder: sudo server-manager"
    fi
}
