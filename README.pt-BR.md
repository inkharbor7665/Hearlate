# Hearlate · Assistente de IA para reuniões em vários idiomas

[简体中文](README.md) · [English](README.en.md) · [Español](README.es.md) · **Português (BR)**

[![Tests](https://github.com/inkharbor7665/Hearlate/actions/workflows/tests.yml/badge.svg)](https://github.com/inkharbor7665/Hearlate/actions/workflows/tests.yml) [![MIT](https://img.shields.io/badge/license-MIT-blue)](LICENSE) [**v1.0.10**](https://github.com/inkharbor7665/Hearlate/releases/tag/v1.0.10)

**Acompanhe a reunião com legendas bilíngues e ata ao vivo. Clique no horário para ouvir o valor exato da proposta.**

O Hearlate grava o áudio do sistema no macOS e no Windows. Se quiser, grave também o microfone em um canal separado. Nenhum robô entra na reunião. As gravações e os documentos ficam no seu computador.

**[▶ Testar uma negociação](https://inkharbor7665.github.io/Hearlate/demo/?lang=pt-BR)**　·　[Site (em chinês)](https://inkharbor7665.github.io/Hearlate/)　·　[macOS · Apple Silicon](https://github.com/inkharbor7665/Hearlate/releases/download/v1.0.10/Hearlate-1.0.10-macOS-arm64.dmg)　·　[Windows · x64](https://github.com/inkharbor7665/Hearlate/releases/download/v1.0.10/Hearlate-1.0.10-Windows-x64.exe)

[Demonstração offline](https://github.com/inkharbor7665/Hearlate/releases/download/v1.0.10/Hearlate-1.0.10-Demo.zip) · [SHA-256](https://github.com/inkharbor7665/Hearlate/releases/download/v1.0.10/SHA256SUMS.txt) · [Guia de instalação e uso](docs/guide.pt-BR.md)

![Legendas flutuantes com botão para ocultar a janela](docs/caption-full.pt-BR.png)

## Acompanhe a conversa desde o início

Escolha o glossário do cliente e o idioma da reunião. Deixe as legendas ao lado da chamada ou clique no ícone do olho para ocultá-las sem interromper a gravação. Perdeu uma frase? Consulte o original ou peça uma explicação ao assistente.

A **ata ao vivo** registra os assuntos, as decisões e as tarefas ao longo da conversa. O Hearlate revisa as legendas com base no contexto e usa o glossário para corrigir nomes e termos técnicos.

![Tela dividida no Mac com legendas bilíngues, assuntos e tarefas](docs/live.pt-BR.png)

## A cotação de US$ 48.500 inclui o frete?

[Abra duas negociações fictícias](https://inkharbor7665.github.io/Hearlate/demo/?lang=pt-BR) e pesquise “frete” para comparar a cotação com a proposta inicial de US$ 51.000. Clique no horário para ouvir o que Elena disse e veja quem se comprometeu a enviar o contrato na sexta-feira. A demonstração dispensa instalação, chave de API e permissão para gravar.

[![Compare as duas cotações e abra a demonstração](docs/review.pt-BR.png)](https://inkharbor7665.github.io/Hearlate/demo/?lang=pt-BR)

## Consulte o que ficou combinado

Pergunte “Quando falamos em 30% de entrada?” e confira a reunião de origem. Reúna as tarefas pendentes, escreva um e-mail de acompanhamento ou envie a ata para um grupo. Os dois aplicativos importam áudio e vídeo e exportam documentos do Word, legendas e Markdown.

[Biblioteca no Mac](docs/main-window.pt-BR.png) · [Legendas compactas](docs/caption-compact.pt-BR.png) · [Conexão rápida no Windows](docs/windows-home.pt-BR.png)

## Escolha sua plataforma

| Recurso | macOS | Windows |
| --- | --- | --- |
| Instalação | Chip da Apple, macOS 14.4 ou posterior, sem notarização | x64, instalador sem assinatura |
| Conexão rápida | Alibaba Cloud Model Studio, OpenAI, xAI Grok, Google Gemini, Groq, Mistral | Igual ao macOS |
| Serviços personalizados | Escolha voz e tradução separadamente, com opção de reconhecimento local | Vários serviços de voz na nuvem e escolha independente do provedor de tradução e atas |
| Sem chave | Voz e tradução da Apple em Macs compatíveis com macOS 26 ou posterior. O modo gratuito não gera atas automaticamente | Teste a demonstração. Reuniões reais exigem um serviço de voz |
| Áudio em dois canais | M4A | WAV |

Os dois aplicativos abrem em chinês simplificado. Escolha português do Brasil, inglês ou espanhol na primeira tela.

**Quanto custa com a sua própria chave?** Pela nossa estimativa, de US$ 0,30 a US$ 8,50 por hora de reunião, conforme o provedor. [Comparar provedores e preços (inglês)](docs/choose-service.en.md)

[Instalar no macOS](docs/guide.pt-BR.md#mac) · [Instalar no Windows](docs/guide.pt-BR.md#windows) · [Provedores e dados no Mac (inglês)](docs/services.en.md)

## Fluxo de dados e privacidade

**Peça autorização antes de gravar.** O áudio do sistema pode incluir outros aplicativos. Teste a opção de ocultar a janela antes de compartilhar a tela, pois alguns sistemas a ignoram. O Hearlate não criptografa os arquivos locais das reuniões.

O serviço de voz na nuvem recebe o áudio. O de tradução pode receber transcrições, termos do glossário e notas. Ao configurar a IA, a ata ao vivo, a revisão das legendas e a correção de termos vêm ativadas e podem gerar custos adicionais. Você pode desativá-las nas configurações. Confira valores e datas importantes na gravação.

## Comentários

Algo não funciona ou falta algum recurso? [Preencha o formulário](https://inkharbor7665.github.io/Hearlate/#feedback). Não é preciso ter conta no GitHub. O formulário está em chinês e exige login no Tencent Docs com WeChat, QQ ou número de telefone, mas você pode responder em português. Se não tiver nenhum deles, [abra uma issue no GitHub](https://github.com/inkharbor7665/Hearlate/issues/new/choose). Não inclua gravações, transcrições reais nem chaves de API.

## Recursos

[Guia de instalação e uso](docs/guide.pt-BR.md) · [CLI e MCP (inglês)](docs/command-line.en.md) · [Novidades](CHANGELOG.md) · [Contribuir](CONTRIBUTING.md) · [Segurança](SECURITY.md) · [MIT](LICENSE)
