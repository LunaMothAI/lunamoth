# Built-in cards

`vesper/` is the default character: 小荧 (Chinese, `vesper.zh.json`) and Vesper
(English, `vesper.en.json`), a small night creature drawn to the light of your
screen who lives on the desktop and works your computer for you. Quick, a bit
mouthy and smug, honest about what she did, and short-spoken so every line can
be read aloud. Written for LunaMoth (drafted with Gemini Neon), MIT like the
rest of this repository.

They are Character Card V2 files (`"spec": "chara_card_v2"`), the format
SillyTavern and most card tools read. The pet uses the Chinese card when the
system language is Chinese and the English one otherwise; pick any other card in
Settings → Character.

What LunaMoth takes from a card: `system_prompt`, `description`, `personality`,
`scenario`, `mes_example`, `post_history_instructions`, `first_mes` (her first
words), the `constant` entries of `character_book` (at most 1500 characters) and
`extensions.chara.user_name` (what she calls you). It does not use
`alternate_greetings` or keyword-triggered lore.
