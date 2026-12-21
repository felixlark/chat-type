# Public text fixtures and private recordings

ChatType's public text fixtures use fictional people, organizations and portable paths. Keep private contacts, dictation history, terminology and account data out of the repository.

Use real recordings from ChatType History with the user's authorization for voice testing. Synthesized speech is prohibited. Keep recordings and transcripts private and publish only anonymized results. Prior synthetic results are historical records. Use the original History audio, with a frozen local reference for accuracy evaluation.

The name-recall fixtures deliberately include several distinct cases:

| Case | Synthetic input | Expected vocabulary |
| --- | --- | --- |
| Homophones remain separate candidates | 顾清和 | 顾清禾、顾青禾 |
| Similar-sounding spelling | 陶新蓝 | 陶星澜 |
| Explicit user correction | 周远洲 | 周远舟 |
| Contact remark with an organization | 周明轩 云城示例组织部 部长 | 周明轩、云城示例组织部 |
| English contact label | Alex Example | Alex Example |

Use these fictional examples for text-only tests.

Published historical reports retain their original timing and outcome summaries.
Personal names and local usernames are removed, with anonymous labels used where
an error relationship matters. An anonymized summary is not a new transcription
or a fresh verification of the historical result.

This content cleanup does not migrate application identifiers, Keychain services,
signing identity, permissions, saved history, terminology data or keyboard policy.
Those compatibility-sensitive identifiers need their own migration and acceptance
work before they can change safely.
