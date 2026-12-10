# translate.nvim

Neovim上で英語のドキュメント、ソースコードのコメント、Rustlingsの問題文などを非同期で翻訳し、フローティングウィンドウに表示する軽量プラグインです。

翻訳エンジンにはローカルの `llama-server`（`plamo-3-translate-2b`）を使用し、PLaMo 3 Translate 公式の **PFML3** プロンプト形式を使って `/v1/completions` エンドポイントへリクエストします。

## 必要環境

- Neovim 0.11 以上
- `curl`
- `llama-server`（`llama.cpp`）と `plamo-3-translate-2b` モデル（GGUF形式など）

## インストールと設定（lazy.nvim）

プラグイン側でキーバインドは強制しないため、好みに応じて設定してください。

```lua
{
  "nyuun571/translate.nvim",
  opts = {
    endpoint = "http://localhost:8080",
    model = "plamo-3-translate-2b",
    source_lang = "en",
    target_lang = "ja",
    timeout = 30,
  },
  keys = {
    {
      "<leader>tw",
      function()
        require("translate").translate_word()
      end,
      desc = "カーソル下の単語を翻訳",
    },
    {
      "<leader>tl",
      function()
        require("translate").translate_line()
      end,
      desc = "現在の行を翻訳",
    },
    {
      "<leader>t",
      function()
        require("translate").translate_visual()
      end,
      mode = "x",
      desc = "選択範囲を翻訳",
    },
  },
}
```

### 手動でキーバインドを設定する例

`setup()` を呼び出した後、`vim.keymap.set` で設定することもできます。

```lua
require("translate").setup({
  endpoint = "http://localhost:8080",
  model = "plamo-3-translate-2b",
  source_lang = "en",
  target_lang = "ja",
  timeout = 30,
})

vim.keymap.set("n", "<leader>tw", function()
  require("translate").translate_word()
end, { desc = "カーソル下の単語を翻訳" })

vim.keymap.set("n", "<leader>tl", function()
  require("translate").translate_line()
end, { desc = "現在の行を翻訳" })

vim.keymap.set("x", "<leader>t", function()
  require("translate").translate_visual()
end, { desc = "選択範囲を翻訳" })
```

## 複数行のコメントを翻訳する

`//`、`///`、`//!` で始まる連続したコメントは、同じ記号の行を空白でつないで翻訳します。元のバッファは変更しません。

```rust
// I am a
// man
```

- 行翻訳では、どちらの行からでも `I am a man` を送信します。空行、本文のないコメント、別のコメント記号、通常のコード行で区切ります。
- 範囲翻訳では、コメント記号を含めて行単位で選択してください。選択した範囲だけを処理します。
- Markdown の箇条書きは項目ごとに区切ります。コード例は、開始と終了のバッククォート3個を含めて範囲選択すると改行を維持できます。

## 設定項目

| オプション | デフォルト値 | 説明 |
| --- | --- | --- |
| `endpoint` | `"http://localhost:8080"` | `llama-server` のURL（`/v1/completions` が自動付与されます） |
| `model` | `"plamo-3-translate-2b"` | リクエスト時に指定するモデル名 |
| `source_lang` | `"en"` | 翻訳元の言語コード（空文字で自動判定） |
| `target_lang` | `"ja"` | 翻訳先の言語コード |
| `timeout` | `30` | リクエストのタイムアウト秒数 |

## フローティングウィンドウの操作

- `q` または `<Esc>`：翻訳結果のウィンドウを閉じる

## llama-server との接続方法

`llama-server` を起動して待ち受け状態にしておきます。デフォルトの接続先は `http://localhost:8080` です。

```bash
llama-server -m plamo-3-translate-2b-Q4_K_M.gguf --port 8080 --alias plamo-3-translate-2b
```

異なるポートやホストで起動した場合は、`setup()` の `endpoint` を合わせて変更してください。
本プラグインは PFML3 形式（`<|plamo:tag|>dataset<|plamo:msg|>translation...`）のプロンプトを `/v1/completions` に直接送信するため、`llama-server` 側でチャットテンプレートを有効化していなくてもそのまま動作します。
