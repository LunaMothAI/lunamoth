# Built-in cards

`quinn/` is Quinn (小Q), the default character: the digital intern of the
LunaMoth project. The cards and avatar come from
[OpenChara/OpenCharaAgent](https://github.com/OpenChara/OpenCharaAgent)
(`cards/Quinn/card.json` and `archive/cards-zh/Quinn.card.zh.json`), original
content under Apache-2.0, stored here in the standard Character Card V2 format.

The pet uses `quinn.zh.json` when the system language is Chinese and
`quinn.en.json` otherwise; pick any other card in Settings.

What LunaMoth reads from a card: name, system_prompt, description,
personality, scenario, mes_example, post_history_instructions, first_mes
(the greeting), the always-on (`constant`) world book entries (at most
1500 characters), and `extensions.chara.user_name`. It does not read
alternate_greetings or keyword-triggered world book entries.
