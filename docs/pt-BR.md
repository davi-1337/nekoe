<img src="rooftop.gif" alt="Maru e Sora no telhado, sob as cerejeiras ao amanhecer">

# Nekoe

**Segure Fn, fale e solte para escrever.** O Nekoe roda na barra de menus do Mac. A barra com o gato acompanha sua voz sem tirar o foco do texto. Quando você solta, o Fonlume 3 termina a transcrição e corrige a frase antes de inseri-la na seleção atual.

[English](../README.md) · [Testes e arquitetura](how-it-works.md) · [Licença](../LICENSE)

<p align="center">
  <img src="home.png" width="44%" alt="Painel em português">
  &nbsp;
  <img src="example.png" width="44%" alt="Exemplo real do Fonlume com voz sintética em português">
</p>

## Rodar em debug

Você precisa de um Mac com Apple Silicon, macOS 14 ou mais recente, ferramentas de linha de comando da Apple com Swift 6.2 ou superior e cerca de 7 GB livres. Se faltarem as ferramentas, rode `xcode-select --install`.

```sh
git clone https://github.com/davi-1337/nekoe.git
cd nekoe
./debug.sh
```

O script prepara o ambiente e verifica os 23 arquivos dos modelos. O primeiro download ocupa 4,61 GB. O app abre em `.build/debug`. Para rodar sem internet depois, use `./debug.sh --offline`.

1. Clique no gato laranja da barra de menus. **Testar exemplo** funciona com a voz sintética do Mac antes mesmo de liberar o microfone.
2. Autorize **Microfone** e **Acessibilidade**. Se o atalho ainda precisar de acesso, autorize **Monitoramento de Entrada**. Se o macOS pedir, encerre e reabra o Nekoe.
3. Clique em um campo, segure **Fn** e fale. Ao soltar, espere o gato terminar. Se mudar de campo nesse intervalo, o texto vai para a seleção que estiver ativa quando a correção terminar.

| Atalho | Ação |
| --- | --- |
| Segurar Fn | Gravar até 90 segundos |
| Soltar Fn | Finalizar e escrever |
| Esc | Cancelar a gravação ou a correção pendente |
| ⌘⌥P | Abrir ajustes |
| ⌘J | Encerrar o app e os modelos |

O Nekoe reserva ⌘J enquanto está aberto. Se a tecla Globo abrir emojis, vá a **Ajustes do Sistema → Teclado** e escolha **Não fazer nada** para a tecla 🌐. Também dá para trocar Fn por **Option direita** ou **Control + Option + Espaço**.

<p align="center">
  <img src="listening.png" width="390" alt="Prévia de fala com o gatinho e o nível do microfone">
</p>

## Se algo sair errado

- **Não apareceu texto?** Confira o campo. Alguns editores web ignoram a digitação por eventos. Clique no gato e em **Última frase** para copiar manualmente. A frase sai da memória após 90 segundos ou ao clicar em **Descartar**.
- **Uma palavra curta saiu em inglês?** Troque **Automático** por **Português**. O modelo às vezes confunde “não” com “no”.
- **A correção mudou o sentido?** Desative **Corrigir texto** para manter a transcrição. Revise nomes, valores e datas. A versão original aparece acima do resultado em **Última frase**.
- **Não apareceu o atalho após autorizar?** Feche com ⌘J, reabra o mesmo app e confira os acessos em **Privacidade e Segurança**. A cópia de debug e a instalada têm identificadores diferentes.

## Instalação opcional

Com o debug encerrado, `./install.sh --check` confere os pré-requisitos. Só `./install.sh` instala o app em `~/Applications/Nekoe.app` e o ambiente em `~/Library/Application Support/Nekoe/Engines`. O script não exige senha de administrador. Não cria abertura automática no login.

Para remover, encerre o app e mova o pacote e a pasta de suporte para o Lixo. A pasta `~/.cache/fonlume-3` pode ser compartilhada com outras demos. Exclua os pesos só se não forem mais usados.

## Privacidade

A voz do microfone fica em memória. O reconhecimento e a edição rodam neste Mac. O Nekoe consulta até oito unidades UTF-16 de cada lado da seleção para ajustar espaços e pontuação. Ele evita campos protegidos identificados pelo sistema. A área de transferência só muda quando você escolhe **Copiar**.

O nome vem de *neko* (gato) e *koe* (voz). Clique no céu para pedir uma estrela cadente.
