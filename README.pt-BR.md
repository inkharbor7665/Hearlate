# Hearlate

[![tests](https://github.com/inkharbor7665/Hearlate/actions/workflows/tests.yml/badge.svg)](https://github.com/inkharbor7665/Hearlate/actions/workflows/tests.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue)](LICENSE)

[简体中文](README.md) · [English](README.en.md) · [Español](README.es.md) · **Português (BR)**

O Hearlate exibe legendas traduzidas em tempo real para reuniões reproduzidas no computador e gera, ao final, uma transcrição bilíngue com horários, ata e página interativa de revisão. Foi feito para quem precisa acompanhar e conferir reuniões em outro idioma. Tanto o aplicativo de barra de menus do macOS quanto o [cliente independente para Windows](windows/) capturam o áudio do sistema diretamente, sem colocar nenhum bot na chamada.

**Baixar 1.0.8** · [Demonstração interativa](https://inkharbor7665.github.io/Hearlate/?lang=pt-BR) · [macOS · Apple Silicon](https://github.com/inkharbor7665/Hearlate/releases/download/v1.0.8/Hearlate-1.0.8-macOS-arm64.dmg) · [Windows · x64](https://github.com/inkharbor7665/Hearlate/releases/download/v1.0.8/Hearlate-1.0.8-Windows-x64.exe) · [ZIP da demonstração offline](https://github.com/inkharbor7665/Hearlate/releases/download/v1.0.8/Hearlate-1.0.8-Demo.zip) · [SHA-256](https://github.com/inkharbor7665/Hearlate/releases/download/v1.0.8/SHA256SUMS.txt)

> **Nota sobre a interface:** O app para Mac abre em chinês simplificado e traduz para o chinês. Na primeira abertura, escolha **English**, **Español** ou **Português (BR)** no topo da janela principal; o idioma da tradução muda junto. Depois, troque em **Ajustes → Geral** (「设置 → 通用」 na interface chinesa), onde também é possível seguir o idioma do sistema. Ao atualizar de uma versão anterior, seus idiomas não mudam. A interface do aplicativo para Windows continua disponível apenas em chinês.

## Teste uma negociação em um minuto

Abra a **[demonstração interativa no navegador](https://inkharbor7665.github.io/Hearlate/?lang=pt-BR)** (interface em inglês, espanhol, português do Brasil e chinês simplificado; idioma falado selecionável entre inglês, espanhol e português), clique em **Testar reunião de exemplo** dentro do app ou extraia o pacote offline e abra `index.html` (ele abre em chinês; escolha seu idioma no canto superior direito). Não exige instalação, chave de API, microfone nem permissão de gravação. O diálogo é fictício e a ata e as tarefas são extraídas localmente por regras determinísticas. A reprodução usa uma voz local instalada no sistema quando disponível, ou apenas legendas cronometradas. Tudo volta ao estado inicial ao fechar.

1. Clique em **Reproduzir** para ouvir Elena informar se a cotação de USD 48.500,00 inclui frete. Clique em qualquer horário para ouvir novamente a partir daquela fala, ou troque o idioma falado na barra do player.
2. Busque por `frete` nas duas reuniões para comparar com a oferta inicial de USD 51.000,00. Limpe a busca e confira **Pagamento** e **Entrega e tarefas**.
3. Abra **Tarefas** para verificar quem se comprometeu a enviar o contrato e confirmar o frete, e marque os itens concluídos.

![Revisão comercial lado a lado de duas reuniões fictícias (interface em inglês)](docs/review.en.png)

### Revisar suas próprias reuniões

Abra **Revisão comercial** para conferir uma reunião processada ou compará-la lado a lado com uma reunião anterior. Filtre por preços e quantidades, condições de pagamento ou entrega e compromissos, e marque **Só a conferir** para encontrar possíveis divergências de números, moeda, unidades ou datas. Os horários válidos na ata levam direto àquele ponto da gravação. As verificações rodam localmente por regras e podem deixar passar casos — confirme sempre no áudio original.

Antes de uma reunião, você pode selecionar um glossário de cliente: gerencie em **Ajustes → Glossários** no macOS, ou salve os termos com 「另存词库」 no Windows. Ao usar serviços em nuvem, os termos selecionados podem ser enviados ao provedor. As tarefas marcadas em reuniões reais ficam salvas localmente (em `跟进.json` dentro da pasta da reunião no Windows).

## Legendas em tempo real e biblioteca de reuniões

![Janela de legendas com as falas anteriores, a tradução atual e o texto original (interface em inglês)](docs/caption-full.en.png)

O modo compacto exibe apenas a tradução atual.

![Janela compacta de legendas (interface em inglês)](docs/caption-compact.en.png)

A janela principal lista todas as reuniões. Clique em qualquer horário em verde para reproduzir a gravação a partir daquele momento.

![Janela principal com lista de reuniões, ata, tempo de fala e barra de reprodução (interface em inglês)](docs/main-window.en.png)

**Peça consentimento aos participantes antes de gravar.** O áudio do sistema captura o som de todos os aplicativos do computador. Feche players e notificações desnecessárias e use fones de ouvido sempre que possível. O Hearlate não inclui chaves de API, modelos, certificados de assinatura nem gravações de exemplo.

| Recurso | macOS | Windows |
| --- | --- | --- |
| Legendas em tempo real | 12 serviços em nuvem ou reconhecimento local; reconecta se cair e assume localmente se instalado | Somente xAI; reconecta se cair |
| Tradução e ata | 15 serviços, incluindo Ollama e LM Studio no seu Mac | xAI Grok ou DeepSeek |
| Gravação | Trilhas separadas de microfone e sistema, exportadas em M4A estéreo | Áudio do sistema e microfone opcional, WAV estéreo |
| Formatos de arquivo | Word (`.docx`), texto puro, HTML interativo com áudio, legendas, Markdown | Texto puro, HTML interativo com áudio |
| Dependências | Python já incluso no app | Electron já incluso no instalador |

Idiomas de reunião: detecção automática ou qualquer idioma listado em [languages.json](meeting_translate/languages.json).

## Instalar no macOS

Requer um Mac com Apple Silicon e macOS 14.4 ou superior. Não precisa instalar Python, FFmpeg nem ferramentas de linha de comando.

1. Baixe o arquivo `macOS-arm64.dmg` na [última versão](https://github.com/inkharbor7665/Hearlate/releases/latest), abra e arraste o Hearlate para **Aplicativos**.
2. Dê um duplo clique no Hearlate. Como o app ainda não é notarizado pela Apple, o macOS avisará que não consegue verificá-lo — clique em **OK / Concluído**.
3. Abra **Ajustes do Sistema → Privacidade e Segurança**, role até o final e clique em **Abrir Mesmo Assim** ao lado do Hearlate. Isso só é necessário na primeira vez.
4. Confira as permissões na janela principal. Em Macs compatíveis, escolha a opção gratuita e baixe os pacotes de idiomas ou use sua chave de API. Reabra a janela pela barra de menus.

### Escolher serviços de reconhecimento de voz e tradução

O Hearlate separa o **reconhecimento de voz** (áudio para texto) da **tradução e ata** (texto para legendas traduzidas e resumos). No macOS, você pode escolher qualquer provedor em nuvem para cada etapa, ou rodar ambos localmente no seu Mac usando o reconhecimento nativo da Apple / Whisper local e Ollama / LM Studio. Veja o comparativo completo em [Choosing Speech Recognition and Translation Services](docs/services.en.md) (em inglês).

**Grátis** é a opção inicial em Macs compatíveis com macOS 26 ou posterior. Baixe os pacotes de reconhecimento e tradução da Apple. Você pode copiar a transcrição para pedir a ata a uma IA. Também pode usar o Hy-MT local ou o Google, que recebe o texto.

**Chave de API própria** é a opção inicial nas versões anteriores. Na Conexão rápida, escolha um provedor tudo-em-um (**xAI Grok** ou **OpenAI** recomendados, além de **Google Gemini**, **Alibaba Cloud Model Studio (Qwen)**, **Groq** e **Mistral**) e cole uma única chave para reconhecimento, tradução e atas automáticas. O provedor escolhido recebe áudio e texto e cobra pelo uso. Você também pode combinar provedores. A tabela a seguir se aplica a essa opção.

| Função | O que faz | Se não estiver configurado |
| --- | --- | --- |
| Reconhecimento de voz (nuvem ou local) | Transforma o áudio da reunião em texto | Não inicia reuniões, a menos que use reconhecimento local |
| Tradução e ata (nuvem ou modelo local) | Traduz legendas e gera a ata | Exibe apenas o texto original; o processamento pós-reunião aguarda configuração |

Provedores em nuvem exigem conta própria e cobram por uso; o botão **Obter chave** abre a página de chaves de cada serviço. As chaves ficam salvas nas Chaves (Keychain) do macOS e nunca são gravadas em arquivos de configuração ou logs.

### Reconhecimento no dispositivo (opcional)

Quando tanto o reconhecimento ao vivo quanto o pós-reunião estão em modo local, o áudio nunca sai do seu Mac. A tradução e a ata ainda usam internet, salvo se você também configurar **Ollama** ou **LM Studio**.

- **Reconhecimento nativo da Apple** — exige macOS 26 ou superior. Baixe os pacotes de idioma necessários em **Ajustes → Serviços**.
- **Whisper local** — clique em **Instalar** na mesma aba para baixar ~2 GB de componentes e modelo (requer 6 GB livres em disco).

Depois de pronto, o reconhecimento local assume automaticamente as legendas se a conexão cair.

### Atualizar e desinstalar

- **Atualizar:** O Hearlate verifica uma vez por dia se há uma versão nova e avisa na janela principal e no menu. Ele nunca baixa nem instala nada sozinho. Para atualizar, encerre o Hearlate e substitua a cópia antiga em Aplicativos pela nova versão. Reuniões, ajustes e chaves no Keychain são mantidos. O macOS pode pedir novamente a liberação do app e as permissões de gravação.
- **Desinstalar:** Remova primeiro as chaves nos Ajustes e arraste o Hearlate para o Lixo. Reuniões e ajustes ficam em `~/Library/Application Support/Hearlate`; apague a pasta se não precisar mais dela.

### Instalar a partir do código-fonte

Basta ter as ferramentas de linha de comando do Xcode (`xcode-select --install`). Na raiz do projeto, execute:

```bash
./install.sh
```

O script baixa uma versão fixa do Python para dentro do app e instala em `~/Applications/Hearlate.app` sem `sudo`. Se o destino já existir, interrompe sem sobrescrever. Passe `--with-local` para instalar o Whisper local junto.

## Usar o Hearlate no macOS

### Durante a reunião

1. Clique em **Iniciar reunião** na janela principal ou em **Iniciar reunião…** no ícone da barra de menus. Título e termos extras são opcionais. Para várias pessoas em volta de um único Mac, mude **Modo da reunião** para **Presencial** para acompanhar o microfone.
2. Confira **Verificação pré-reunião**. No primeiro uso, permita acesso ao microfone e ao áudio do sistema quando o macOS solicitar; você também pode usar **Teste de som**.
3. Clique em **Iniciar gravação**. A janela de legendas mostra apenas o outro lado. Passe o mouse sobre ela para ajustar o tamanho da fonte, ativar o modo compacto, marcar momentos importantes, voltar no texto ou encerrar.
4. Clique nas legendas para rolar de volta. Na parte inferior, anote observações, pergunte o que acabou de ser dito, peça ajuda para responder ou traduza o que você quer dizer para o idioma da outra parte.
5. Se o idioma selecionado estiver errado e nenhum texto aparecer, a janela avisa. Você pode trocar o idioma durante a reunião em **Idioma da reunião**, no ícone da barra de menus, e transcrever novamente o último minuto.
6. Clique em **Encerrar** e aguarde o processamento em segundo plano. Ao concluir, abra a reunião pela janela de legendas ou pelo menu.

Quando Zoom, Teams ou outros apps de reunião ativam o microfone, o Hearlate pergunta se você quer gravar — nunca inicia sozinho. Desative esse aviso em **Ajustes → Geral**, onde também é possível definir atalhos globais para gravar e marcar pontos importantes (desativados por padrão).

### Depois da reunião

- **Áudio ausente** — No Mac, as interrupções são indicadas por faixa. Escolha um intervalo para ouvir a partir de dois segundos antes. Retomar a gravação não recupera o áudio perdido.
- **Ler e ouvir:** A ata destaca números, valores e datas. Suas notas, marcações e o tempo de fala de cada pessoa ficam na mesma página. Reuniões longas podem ser divididas em tópicos para navegar por capítulo.
- **Tarefas:** As pendências de todas as reuniões ficam reunidas em uma única lista; marque o que concluiu ou envie para o Lembretes da Apple.
- **Buscar e perguntar:** Pesquise em todas as reuniões ou faça perguntas sobre uma ou várias reuniões, com citações de horário. Confira **Resumo pré-reunião** antes de uma nova conversa.
- **Editar:** Renomeie reuniões e falantes, corrija palavras mal reconhecidas, gere a ata com outro modelo, retraduza para outro idioma, retranscreva a partir do áudio salvo ou adicione termos ao glossário.
- **Exportar e compartilhar:** Exporte em 6 formatos (SRT, VTT, Markdown, CSV, JSON, texto), rascunhe um e-mail de acompanhamento ou envie a ata para Feishu, DingTalk, WeCom, Slack ou webhook próprio (sempre com confirmação). Clique com o botão direito em qualquer trecho para salvar o recorte de áudio.
- **Importar:** Processe gravações de áudio ou vídeo já existentes (vários arquivos ou pastas inteiras; os originais são apenas lidos).
- **Limpeza:** Veja quanto espaço os áudios ocupam em **Ajustes → Geral** e mova gravações antigas para o Lixo mantendo textos e atas.

Cada reunião é salva em uma pasta contendo `Reprodução.html`, `Ata.docx`, `Transcrição (original e tradução).docx`, `Transcrição.txt` e `Audio.m4a`. Os nomes seguem o idioma da interface quando a reunião é processada pela primeira vez e depois não mudam; reuniões antigas mantêm os nomes em chinês. Ao mover a pasta, mantenha o áudio e o HTML juntos. No M4A estéreo, o canal esquerdo é o seu microfone e o direito é o áudio do sistema.

**As atas são geradas por IA e podem conter erros de reconhecimento.** As marcas de tempo são verificadas apenas para garantir que correspondem a um trecho existente. Confirme sempre valores, datas, compromissos e quem disse o quê na gravação.

Todo esse fluxo também funciona por linha de comando, além de incluir um servidor MCP somente leitura para ferramentas de IA como Claude Desktop. Veja [Command Line and AI Tools (MCP)](docs/command-line.en.md) (em inglês).

## Fluxo de dados e privacidade

- Com reconhecimento em nuvem, as legendas ao vivo enviam o áudio do sistema e o glossário; o processamento pós-reunião envia trechos de ambas as trilhas e o glossário. Os serviços podem cobrar por uso.
- **Trocar o reconhecimento para local continua enviando texto para a tradução online**, salvo se você também escolher Ollama ou LM Studio (sem provedor reserva em nuvem). O serviço de tradução recebe falas, contexto recente e glossário; na ata recebe também título, horário, transcrição completa e suas notas. Se houver provedor reserva, ele recebe os mesmos dados quando o principal falhar. Detalhes em [What each service receives](docs/services.en.md#what-each-service-receives).
- Com um serviço de tradução configurado, **a ata ao vivo, a calibração de legendas e a correção de termos vêm ativadas por padrão**. Durante a reunião, elas enviam continuamente falas, traduções e glossário a esse serviço; a ata ao vivo envia também suas notas e o título. Isso aumenta o uso e o custo. Você pode desativá-las nos ajustes gerais e de legendas. A rota gratuita nunca chama um serviço online para esses recursos.
- **Ocultar janelas no compartilhamento de tela** é apenas um pedido ao sistema. Versões recentes do macOS e alguns apps de reunião o ignoram, então outras pessoas ainda podem ver as janelas. Em reuniões importantes, compartilhe uma única janela.
- Ativar **Ocultar números** em **Ajustes → Serviços** substitui telefones, e-mails, documentos de identidade chineses e números de cartão por marcadores antes de enviar texto à tradução em nuvem. Nomes e endereços não são ocultados, e o reconhecimento em nuvem continua ouvindo o áudio original.
- Enviar tarefas para o Lembretes apenas cria novos lembretes; nunca altera nem apaga os existentes.
- A integração com o Calendário vem desligada por padrão. Quando ativada, é somente leitura; nomes dos participantes entram no glossário de reconhecimento.
- A verificação diária consulta no GitHub o número da versão mais recente. Não envia conteúdo das reuniões nem ajustes; o GitHub vê seu endereço IP, como qualquer site. Desative em **Ajustes → Geral**.
- O envio para grupos de chat compartilha apenas a ata e as tarefas, sempre após confirmação manual. As URLs de webhook ficam no Keychain.
- Gravações, transcrições, estados e arquivos ficam no seu computador sem criptografia própria do Hearlate. Se escolher uma pasta sincronizada em nuvem, valem as regras daquele serviço.
- O processamento pós-reunião valida quantidade de trilhas e duração. Só depois que tudo termina com sucesso as gravações temporárias gerenciadas pelo app vão para o Lixo (ou são mantidas com `keep_raw`). Se tradução ou ata falharem, o áudio original e os resultados parciais são preservados para nova tentativa pelo menu.

## Configuração no macOS

O diretório de dados padrão é `~/Library/Application Support/Hearlate`. A maioria das opções pode ser alterada nos Ajustes ou editando `config.json` nesse diretório e reiniciando o app. Os padrões compartilhados entre Swift e Python estão em [defaults.json](meeting_translate/defaults.json). Uma configuração inválida bloqueia o início da reunião para evitar usar um modo indesejado.

| Chave | Descrição |
| --- | --- |
| `language`, `target_language` | Idioma da reunião (`auto` ou código em [languages.json](meeting_translate/languages.json)) e idioma de tradução (`zh-Hans` em uma instalação nova; muda com o idioma de interface escolhido na primeira abertura) |
| `live_asr`, `final_asr` | Provedor de reconhecimento ao vivo e pós-reunião (padrão `xai`). Veja [Choosing Services](docs/services.en.md) |
| `chat_provider` | Provedor de tradução e ata; vazio usa DeepSeek |
| `live_model`, `final_model`, `summary_model` | Modelos para legendas ao vivo, tradução completa e ata; vazio usa o padrão |
| `chat_base_url`, `stt_base_url` | Endereços personalizados (somente HTTPS, exceto localhost). Chaves e conteúdo são enviados a essa URL |
| `keychain_service`, `chat_key_service` | Nomes personalizados de serviço no Keychain (normalmente vazios) |
| `meeting_context`, `vocabulary` | Contexto opcional da reunião e vocabulário geral separado por vírgulas |
| `customer_glossaries` | Mapa de glossários por nome para termos separados por vírgulas |
| `detect_meetings` | Perguntar se deve gravar quando um app de reunião usa o microfone |
| `check_updates` | Consultar o GitHub uma vez por dia e avisar quando houver uma versão nova (ativado por padrão) |
| `record_hotkey`, `mark_hotkey` | Atalhos globais para gravar e marcar pontos importantes (ex.: `control+option+M`); vazio desativa |
| `use_calendar` | Preencher título e participantes pelo Calendário (desativado por padrão) |
| `caption_size`, `caption_opacity` | Tamanho da fonte e opacidade do fundo das legendas |
| `caption_original`, `caption_highlight`, `compact` | Mostrar original, destacar números/datas, modo compacto |
| `echo_reduction`, `diarize` | Supressão de eco pós-reunião (apenas na cópia de reconhecimento) e identificação de falantes |
| `whisper_model`, `model_cache` | ID ou caminho absoluto do modelo Whisper local e diretório de cache |
| `python` | Vazio usa o Python embutido; interpretador próprio precisa de [requirements.txt](requirements.txt) e [requirements-local.txt](requirements-local.txt) |
| `output_dir`, `trash_dir`, `keep_raw` | Pasta de arquivos, pasta de Lixo e opção para manter gravações temporárias |

Para provedor reserva, modelos de ata, substituições automáticas de palavras, sincronização de notas em Markdown e exportações automáticas, veja [Related settings](docs/services.en.md#related-settings).

Os caminhos aceitam caminhos absolutos e `~/`; caminhos relativos partem do diretório de dados. Os termos do glossário são combinados por prioridade (sessão → glossário escolhido → vocabulário geral), sem duplicatas, até 100 termos de no máximo 50 caracteres. Exemplo de `config.json`:

```json
{
  "language": "en",
  "target_language": "pt",
  "output_dir": "~/Documents/MeetingNotes",
  "vocabulary": "Milestone, Review",
  "customer_glossaries": {"Alinhamento semanal": "Sprint, Roadmap"},
  "keep_raw": true
}
```

### Caminhos personalizados e variáveis de ambiente

| Variável | Finalidade |
| --- | --- |
| `MEETING_INSTALL_DIR` | Diretório de instalação do `install.sh` (padrão `~/Applications`) |
| `MEETING_HOME` | Diretório de dados personalizado; use o mesmo caminho absoluto na instalação e na execução |
| `MEETING_OUTPUT_DIR`, `MEETING_LOG_DIR` | Sobrescrevem em tempo de execução as pastas de arquivos e logs (padrão `Archives` e `Logs`) |
| `MEETING_KEEP_RAW=1` | Manter gravações temporárias nesta execução |
| `XAI_API_KEY`, `DEEPSEEK_API_KEY` (e demais variáveis `env` dos provedores) | Fornecer chaves ao iniciar pelo terminal (têm prioridade sobre o Keychain; ignoradas ao abrir pelo Finder) |
| `MEETING_KEYCHAIN` | Arquivo de Keychain alternativo para desenvolvimento e testes |
| `MEETING_SIGN_ID` | Identidade local de assinatura na compilação (padrão ad-hoc) |
| `MEETING_BUILD_CACHE` | Cache do pacote Python na compilação (padrão `~/Library/Caches/Hearlate-build`) |

Se você já tiver um modelo MLX Whisper em disco, aponte `whisper_model` para o caminho absoluto da pasta antes de instalar o reconhecimento local para evitar baixar novamente.

### Solução de problemas

- **Não abre / desenvolvedor não verificado:** Siga o passo 3 de [Instalar no macOS](#instalar-no-macos). Se «Abrir Mesmo Assim» não aparecer, dê um duplo clique no app uma vez e volte em Privacidade e Segurança.
- **Nenhuma legenda aparece:** Abra **Verificação pré-reunião** na tela de iniciar reunião, use **Teste de som** para confirmar que o áudio do sistema está chegando e confira o idioma da reunião. Se trocou de provedor, clique em **Testar** em **Ajustes → Serviços**.
- **Aviso de que o áudio não está sendo salvo:** O disco está cheio ou não aceita gravação. A gravação continua sozinha quando você libera espaço; o trecho que não foi salvo fica em silêncio e não pode ser recuperado.
- **Aviso de que o microfone não está conectado:** O Hearlate reconecta automaticamente. Se não conseguir, escolha outro microfone em **Ajustes do Sistema → Som → Entrada**.
- **Falha ao instalar reconhecimento local:** Verifique internet e espaço livre e clique em **Instalar** novamente (o download parcial é reaproveitado). Veja detalhes em `Logs/local-install.log`.
- **Falha no processamento pós-reunião:** Confira `Logs/finalize.log`, `status/` e `录制中/` sem apagar a gravação. Respostas explicitamente vazias permanecem em branco; timeouts ou tempos ausentes são tentados novamente (com fallback local se instalado). Erros de rede ou chave pausam o processo para que a nova tentativa complete apenas o que faltou.
- **Consultar códigos de erro:** Erros pós-reunião ficam em `Logs/finalize.log`; erros ao vivo ficam em `Logs/app.log`. Os logs registram apenas tipo e código do erro, nunca o corpo das respostas.
- **Reprocessar uma reunião pelo terminal:** Normalmente use **Reprocessar reuniões pendentes** no menu. Para rodar manualmente em uma pasta com `meta.json` e ao menos uma trilha WAV:

```bash
RES="/Applications/Hearlate.app/Contents/Resources"
DATA="${MEETING_HOME:-$HOME/Library/Application Support/Hearlate}"
MEETING_KEEP_RAW=1 "$RES/python/bin/python3.12" -IB "$RES/py/finalize.py" "$DATA/录制中/<pasta-reuniao>"
```

| Registro | Causa comum |
| --- | --- |
| `MissingKeyError` | Chave necessária ausente no Keychain |
| `HTTP 400` | Chave inválida (ex.: xAI), nome de modelo ou parâmetro incorreto |
| `HTTP 401` | Chave inválida (ex.: DeepSeek ou outro provedor) |
| `HTTP 402` | Saldo insuficiente na conta |
| `HTTP 403` | Conta sem permissão para o modelo ou endpoint |
| `HTTP 429` | Limite de requisições atingido ou cota esgotada |
| `HTTP 5xx` | Falha no servidor do provedor; tente novamente mais tarde |
| `URLError`, `TimeoutError`, `NSURLErrorDomain` | Falha de rede ou timeout (se vier junto com código HTTP, siga o código HTTP) |

## Windows

<img src="docs/windows-home.png" width="420" alt="Tela principal no Windows (interface em chinês)">

Baixe e execute o [instalador Windows x64](https://github.com/inkharbor7665/Hearlate/releases/download/v1.0.8/Hearlate-1.0.8-Windows-x64.exe). Ele instala no diretório do usuário e já inclui Electron, dispensando Node.js. Como o instalador não é assinado, o Windows pode avisar sobre editor desconhecido — confira a origem e o [SHA-256](https://github.com/inkharbor7665/Hearlate/releases/download/v1.0.8/SHA256SUMS.txt).

Para rodar a partir do código-fonte, você precisa de Node.js 22 e npm. No PowerShell, a partir da raiz do projeto:

```powershell
Set-Location windows
npm ci
npm start
```

O Windows usa uma chave da **xAI Grok** para reconhecimento, tradução e atas. Você ainda pode usar o **DeepSeek** para tradução e atas. As chaves são armazenadas com o `safeStorage` do Electron, e o app recusa salvá-las se a criptografia do sistema não estiver disponível; troque ou remova em 「管理密钥」 (Gerenciar chaves). A gravação exige um dispositivo de reprodução ativo; microfone é opcional. O Windows pode exibir um aviso de compartilhamento de tela, mas apenas o áudio é gravado.

Os dados do app ficam em `%APPDATA%\Hearlate` e as reuniões em `Hearlate` na pasta Documentos (sobrescreva com caminhos absolutos em `MEETING_HOME` e `MEETING_OUTPUT_DIR`). O cliente Windows tem código independente: não lê o `config.json` do macOS e não conta com fallback local via Whisper.

## Desenvolvimento e testes

Relatos de bugs, melhorias de documentação e pull requests são bem-vindos. Leia [CONTRIBUTING.md](CONTRIBUTING.md), [CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md) e participe das [Discussions](https://github.com/inkharbor7665/Hearlate/discussions). Problemas de segurança devem ser informados em sigilo conforme [SECURITY.md](SECURITY.md). Mudanças de versão estão em [CHANGELOG.md](CHANGELOG.md) (em chinês).

- `./build.sh` ou `./build.sh --dry` compila, assina e verifica um app temporário sem instalar nem abrir. Passe `--with-runtime` para incluir o Python.
- `bash tests/run.sh` roda testes offline de Swift e Python em uma sessão desktop do macOS (requer apenas Xcode Command Line Tools; usa pasta de dados temporária, Keychain temporário, áudio sintético e servidores simulados).
- `./package.sh` gera o DMG do macOS em `dist/`.
- Ao enviar uma tag `v*`, o CI compila automaticamente o DMG do macOS, instalador Windows, ZIP de demonstração e `SHA256SUMS.txt` em um rascunho de release.
- `bash tests/preview.sh` gera prévias fictícias em pasta temporária (usadas para as capturas de macOS em `docs/`). Por padrão gera a interface em chinês; acrescente `en`, `es` ou `pt-BR` para outro idioma. As capturas em inglês terminam em `.en.png`.
- Em `windows/`, execute `npm ci` e depois `npm test` (testes de interface requerem Google Chrome; testes Electron requerem sessão desktop). `npm run dist` gera o instalador Windows.
- Com Ruff instalado, execute `ruff check .` e `ruff format --check .`.

| Código-fonte | Responsabilidade |
| --- | --- |
| `MeetingTranslate.swift`, `Configuration.swift` | Inicialização, captura de áudio, ciclo da reunião e configuração |
| `windows/review/` | Página compartilhada de demonstração offline e revisão comercial |
| `UI/` | Interfaces SwiftUI do macOS (legendas, janela principal, ajustes, barra de menus); estilos em `Theme.swift` |
| `Services.swift`, `Settings.swift` | Catálogo de provedores, Keychain e instalador opcional de reconhecimento local |
| `LiveSpeech.swift`, `LiveWorker.swift`, `LiveRouting.swift`, `LiveTranslate.swift` | Reconhecimento ao vivo em nuvem e local, reconexão e tradução ao vivo |
| `Privacy.swift` | Ocultação de números sensíveis antes da tradução em nuvem |
| `Updates.swift` | Verificação diária de versões novas |
| `Sentences.swift`, `Glossary.swift`, `MeetingNotes.swift` | Quebra de frases, mesclagem de glossários, anotações e marcações |
| `CaptionWatch.swift`, `RecordingWatch.swift`, `AudioClip.swift` | Detecção de falta de texto ou idioma errado, áudio não salvo ou microfone desconectado; recorte de trechos de áudio |
| `MeetingDetector.swift`, `MeetingCalendar.swift`, `TodoReminders.swift`, `HotKey.swift` | Detecção de apps de reunião, Calendário, Lembretes e atalhos globais |
| `system-speech/` | Binário auxiliar para o reconhecimento nativo da Apple |
| `runtime.sh`, `package.sh`, `install_local.py` | Empacotamento do Python, DMG e instalador do Whisper local |
| `hearlate.py`, `live_worker.py`, `finalize.py` | Pontos de entrada Python chamados pelo Swift |
| `meeting_translate/config.py`, `defaults.json`, `providers.json` | Resolução de caminhos, padrões compartilhados, validação e catálogo de provedores |
| `audio.py`, `speech.py`, `cloud.py`, `local.py`, `system.py`, `live.py` | Segmentação de áudio, reconhecimento nuvem/Whisper/Apple e worker ao vivo |
| `transcription.py`, `quality.py`, `translation.py` | Retentativas, deduplicação, verificação, tradução e ata |
| `pipeline.py`, `archive.py`, `playback.py`, `exports.py` | Fluxo pós-reunião, recuperação de estado, arquivamento e exportação |
| `library.py`, `assistant.py`, `todos.py`, `notes.py`, `push.py`, `mcp.py` | Busca, perguntas e rascunhos, tarefas, notas, envio para chats e servidor MCP |
| `windows/` | Cliente independente em Electron e suíte de testes |

## Licença

O código-fonte está sob a [Licença MIT](LICENSE). Componentes de terceiros, modelos e serviços em nuvem seguem seus respectivos termos.
