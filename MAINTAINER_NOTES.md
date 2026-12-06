# Notas do mantenedor / Maintainer notes

Este repositório é um **fork mantido** do [Cu-chi/cuchi_computer](https://github.com/Cu-chi/cuchi_computer).
Todo o código original é de autoria do **Cu-chi** e segue sob a licença **GPL-3.0** (veja `LICENSE`).

> This is a maintained fork of Cu-chi/cuchi_computer. All original code is authored by Cu-chi and remains under GPL-3.0.
> Fork changes focus on server-side hardening, Portuguese (pt-BR) localization and Qbox/ox_lib integration.

## Pontos de referência

| Referência | O que é |
|---|---|
| tag `upstream-2025-12-18` | `main` original do Cu-chi no momento do fork (commit `604df68`), intacta |
| tags `v1.0.0` … `v1.1.1` | versões publicadas pelo autor original |
| remoto `upstream` | `https://github.com/Cu-chi/cuchi_computer.git`, para trazer novidades do original |

## Objetivos do fork

1. **Segurança no servidor (server-side validation).** Não confiar em dados vindos do cliente (NUI): validação de tipo, tamanho e HTML, limite de tentativas (rate limiting) e senhas com hash.
2. **Localização pt-BR** completa no jogo e na interface.
3. **Integração Qbox / ox_lib / ox_target.**
4. **Contribuição de volta.** Correções genéricas são oferecidas ao projeto original via pull request.

## Fluxo de trabalho

- `main` deste fork = versão mantida.
- Cada mudança entra por pull request, com um assunto por commit (`tipo(onde): o que mudou`).
- Para atualizar com o original: `git fetch upstream` e `git merge upstream/main`, revisando conflitos.
- Créditos de terceiros que contribuírem com adaptações ficam registrados no `CHANGELOG` do fork.

## Uso de IA

Parte da manutenção é feita com apoio de IA (Claude Code), sempre com revisão humana antes de cada merge.
