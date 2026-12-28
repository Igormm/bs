#!/usr/bin/env bs
# shellcheck shell=bash
# tests/unit/test_ps1_config_unit.sh — Unit tests for PS1 configuration module
# tests/unit/test_ps1_config_unit.sh — Модульные тесты для модуля конфигурации PS1
#
# Этот файл содержит unit тесты для модуля ps1config.
# This file contains unit tests for the ps1config module.

set -euo pipefail

# Подключаем тестовый фреймворк (пути от расположения скрипта)
# Source test framework (paths relative to the script location)
readonly TEST_SCRIPT_DIR="$(bs::script_dir)"
readonly BS_PROJECT_ROOT="$(cd "${TEST_SCRIPT_DIR}/../.." && pwd)"

source "${TEST_SCRIPT_DIR}/../testframework.sh"

# Подключаем bootstrap BS (ядро загружается через loader)
# Source BS bootstrap (core is loaded via the loader)
export BS_SILENT=1
source "${BS_PROJECT_ROOT}/bootstrap/init.sh"

# lib-модули подключают core через BS_HOME (pre-existing расхождение BS_ROOT/BS_HOME)
# lib modules source core via BS_HOME (pre-existing BS_ROOT/BS_HOME mismatch)
export BS_HOME="${BS_PROJECT_ROOT}"

# Главная функция тестов
main() {
    print_header "PS1 Configuration Unit Tests"
    print_header "Модульные тесты конфигурации PS1"
    
    testframework::init
    
    # Тест 1: Инициализация модуля
    testframework::section "Module Initialization / Инициализация модуля"
    load "lib/ui/ps1config"
    testframework::assert_true "${PS1_CONFIG_INITIALIZED:-}" "Module initialized"
    testframework::assert_equal "1.0.0" "$PS1_CONFIG_VERSION" "Version correct"
    
    # Тест 2: Темы
    testframework::section "Themes / Темы"
    
    # Проверяем все темы
    local themes=("default" "powerline" "minimal" "time" "rainbow")
    for theme in "${themes[@]}"; do
        ps1config::set_theme "$theme"
        testframework::assert_equal "$theme" "$(ps1config::get_current_theme)" "Theme $theme set correctly"
    done
    
    # Тест 3: Git информация
    testframework::section "Git Information / Информация о Git"
    
    # Создаем временный git репозиторий
    local temp_dir
    temp_dir=$(mktemp -d)
    utils::quiet pushd "$temp_dir"
    
    utils::quiet git init || {
        # popd и rm выполняются ниже в любом случае / popd and rm happen below anyway
        utils::quiet_err log::warn "Git not available, skipping git tests" || true
    }
    
    if [[ -d .git ]]; then
        # Проверяем git info
        local git_info
        git_info=$(ps1config::git_info)
        testframework::assert_true "${#git_info} -gt 0" "Git info returned"
        
        # Создаем файл и коммитим (identity только для этого коммита:
        # в чистых окружениях/контейнерах user.name не настроен)
        # Create a file and commit (identity scoped to this commit only:
        # clean environments/containers have no user.name configured)
        echo "test" > test.txt
        utils::quiet git add test.txt
        utils::quiet git -c user.name="BS Test" -c user.email="bs-test@localhost" commit -m "Test commit"
        
        git_info=$(ps1config::git_info)
        testframework::assert_true "${#git_info} -gt 0" "Git info with commit"
    fi
    
    utils::quiet popd
    rm -rf "$temp_dir"
    
    # Тест 4: SSH обнаружение
    testframework::section "SSH Detection / Обнаружение SSH"
    
    # detect_ssh смотрит на SSH_CLIENT и SSH_TTY; их могло принести внешнее SSH-окно,
    # из которого запущен тест, — сохраняем и снимаем оба, иначе «без SSH» ложно /
    # detect_ssh looks at SSH_CLIENT and SSH_TTY; an outer SSH window running the tests
    # may leak them in — save and unset both, or "without SSH" is a lie
    local original_ssh_client="${SSH_CLIENT:-}"
    local original_ssh_tty="${SSH_TTY:-}"
    
    # Тестируем без SSH
    unset SSH_CLIENT SSH_TTY
    ps1config::detect_ssh
    testframework::assert_equal "" "$PS1_CONFIG_SSH_INFO" "No SSH detected"
    
    # Тестируем с SSH
    export SSH_CLIENT="192.168.1.100 12345 22"
    ps1config::detect_ssh
    testframework::assert_true "${#PS1_CONFIG_SSH_INFO} -gt 0" "SSH detected"
    
    # Восстанавливаем исходные значения
    if [[ -n "$original_ssh_client" ]]; then
        export SSH_CLIENT="$original_ssh_client"
    else
        unset SSH_CLIENT
    fi
    if [[ -n "$original_ssh_tty" ]]; then
        export SSH_TTY="$original_ssh_tty"
    else
        unset SSH_TTY
    fi
    
    # Тест 5: Виртуальное окружение
    testframework::section "Virtual Environment / Виртуальное окружение"
    
    # Сохраняем исходные значения
    local original_venv="${VIRTUAL_ENV:-}"
    local original_conda="${CONDA_DEFAULT_ENV:-}"
    
    # Без виртуального окружения
    utils::quiet_err unset VIRTUAL_ENV || true
    utils::quiet_err unset CONDA_DEFAULT_ENV || true
    ps1config::detect_virtualenv
    testframework::assert_equal "" "$PS1_CONFIG_VIRTUALENV_INFO" "No venv detected"
    
    # С VIRTUAL_ENV
    export VIRTUAL_ENV="/home/user/venv"
    ps1config::detect_virtualenv
    testframework::assert_true "${#PS1_CONFIG_VIRTUALENV_INFO} -gt 0" "Venv detected"
    testframework::assert_true "\$PS1_CONFIG_VIRTUALENV_INFO =~ venv" "Correct venv name"
    
    # С CONDA
    unset VIRTUAL_ENV
    export CONDA_DEFAULT_ENV="base"
    ps1config::detect_virtualenv
    testframework::assert_true "${#PS1_CONFIG_VIRTUALENV_INFO} -gt 0" "Conda detected"
    
    # Восстанавливаем исходные значения
    if [[ -n "$original_venv" ]]; then
        export VIRTUAL_ENV="$original_venv"
    else
        unset VIRTUAL_ENV
    fi
    
    if [[ -n "$original_conda" ]]; then
        export CONDA_DEFAULT_ENV="$original_conda"
    else
        unset CONDA_DEFAULT_ENV
    fi
    
    # Тест 6: Настройка времени
    testframework::section "Time Configuration / Настройка времени"
    
    ps1config::set_time_format "%Y-%m-%d"
    testframework::assert_equal "%Y-%m-%d" "$PS1_CONFIG_TIME_FORMAT" "Time format set"
    
    ps1config::set_time_format "%H:%M"
    testframework::assert_equal "%H:%M" "$PS1_CONFIG_TIME_FORMAT" "Time format changed"
    
    # Тест 7: Сброс
    testframework::section "Reset / Сброс"
    
    ps1config::reset
    testframework::assert_equal "default" "$(ps1config::get_current_theme)" "Reset to default"
    
    # Вывод сводки
    testframework::summary
}

# Запуск тестов
main "$@"
