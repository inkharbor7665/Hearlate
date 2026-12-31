# Which provider to pick, and what a one-hour call costs

[简体中文](choose-service.md) · **English**

Hearlate itself is free. When you use your own key, the provider bills you directly for speech recognition, translation and minutes.

**All amounts below are estimates. They have not been measured on real calls.** Prices were checked on December 31, 2026. Each provider's own page is the final word.

## Start with what you need

| You want | Pick | Roughly, per one-hour call |
| --- | --- | --- |
| No cost, on a Mac with macOS 26 or later | **Free mode**. No key, but no automatic minutes | $0 |
| Words as they are spoken with a single key | **OpenAI** (recommended) | $1.50 to $1.70 |
| The lowest price with a single key | **Alibaba Cloud Model Studio** (next choice) | $0.30 to $0.40 |
| Google's services, for a little less than OpenAI | **Google Gemini**, paid tier (next choice) | $1 to $1.60 |
| Words as they are spoken at a low price, and two keys are fine | **xAI Grok for speech + DeepSeek for translation** | $0.50 to $1 |

Not sure? Start with OpenAI. Alibaba Cloud Model Studio and Gemini show captions after each sentence, so they appear a little later. **In mainland China or Hong Kong, choose Alibaba Cloud Model Studio**, because OpenAI and Google do not list either as a supported region.

## Compare providers

These are the six Quick Connect providers. One key covers speech, translation and minutes.

| Provider | Per hour | Captions | Keep in mind |
| --- | --- | --- | --- |
| Alibaba Cloud Model Studio | $0.30 to $0.40 | After each sentence | Connects to the Beijing region by default and bills in yuan |
| Groq | $0.30 to $0.50 | After each sentence | The free plan allows 100 requests a day, too few for one call. You need the Developer plan |
| Mistral | $0.40 to $0.60 | After each sentence | |
| Google Gemini | $1 to $1.60 | After each sentence | On the free tier, Google uses your content to improve its products. Use the paid tier for real calls |
| OpenAI | $1.50 to $1.70 | As people speak | Most of the cost is live speech recognition |
| xAI Grok | $3.50 to $8.50 | As people speak | Speech is cheap, but the translation model is not. To save, keep Grok for speech and use DeepSeek for translation |

**Check that the provider serves your country before you sign up.** OpenAI and Google publish lists of supported regions, and neither includes mainland China or Hong Kong.

## Set it up

1. In Hearlate, open Settings → Services, choose a provider and click **Get key**. Its website opens.
2. Create an account and add a small amount of credit. If the provider offers a monthly limit, set one.
3. Create an API key, paste it into Hearlate and verify it. A key can spend your money, so never share it or include it in a screenshot.
4. Record a 10-minute test, check what the provider charged and multiply by 6. That is your own hourly price, and it beats any estimate here.

**To combine xAI Grok and DeepSeek:** choose the custom setup, select xAI Grok for speech recognition and DeepSeek for translation and minutes, then enter one key for each.

## Spend less

- **Change the translation provider.** With xAI Grok, nearly all the cost is translation and minutes. Switching those to DeepSeek saves the most.
- **Turn off the three automatic extras.** Live minutes, caption refinement and AI term correction are on by default and call the translation service throughout the meeting. Turning them all off saves roughly a quarter to a third with xAI Grok, and less than $0.50 with the others. You still get full minutes after the call.
- **Avoid DeepSeek's peak hours.** Prices double on weekdays from 9:00 to 12:00 and 14:00 to 18:00, Beijing time.

The usage shown in a meeting's details covers processing after the call only. Live captions and live minutes are not included, so your bill will be higher.

## How these numbers were worked out

They are based on the length of the prompts Hearlate really sends and on its default models, with no discount for caching. One US dollar is rounded to 7 yuan.

- A 60-minute call where the other side talks for 36 to 55 minutes and you talk for part of it. The low figure is a quieter call. The high one is near-constant speech.
- Audio is counted twice: once live, and once after the call for the spoken parts of both tracks.
- All three automatic extras are on. There is no glossary or meeting context. Adding them increases usage.
- Providers that show words as people speak also retranslate unfinished sentences, which adds up to thousands of requests an hour.
- **xAI Grok is the least certain.** Its model reasons before it answers, and that reasoning is billed. The amount is not published and we have not measured it, so the range is wide.

<details>
<summary>Models and prices used</summary>

Text prices are per million tokens, written as input / output.

| Provider | Live speech | Speech after the call | Captions and live minutes | Final minutes | Official prices |
| --- | --- | --- | --- | --- | --- |
| Alibaba Cloud Model Studio | `qwen3-asr-flash` ¥0.00022/s | Same | `qwen3.5-flash` ¥0.2 / ¥2 | `qwen3.8-max` ¥12 / ¥36 | [Open](https://help.aliyun.com/zh/model-studio/model-pricing) |
| Groq | `whisper-large-v3-turbo` $0.04/hour, 10-second minimum per request | Same | `openai/gpt-oss-120b` $0.33 / $0.71 | Same | [Open](https://console.groq.com/docs/models) |
| Mistral | `voxtral-mini-latest` $0.003/min | Same | `mistral-small-latest` $0.15 / $0.60 | `mistral-large-latest` $0.70 / $2.10 | [Open](https://docs.mistral.ai/inference/pricing) |
| Google Gemini | `gemini-transcribe-1`, about $0.0032/min | Same | `gemini-3.5-flash-lite` $0.30 / $2.50 | `gemini-3.8-flash` $1.50 / $7.50 (price from January 1, 2027; also translates the full transcript) | [Open](https://ai.google.dev/gemini-api/docs/pricing) |
| OpenAI | `gpt-live-transcribe` $0.017/min | `gpt-transcribe` $0.0045/min | `gpt-6-luna` $0.10 / $0.50 | `gpt-6.2-sol` $2 / $10 | [Open](https://developers.openai.com/api/docs/pricing) |
| xAI Grok | `grok-voice-transcribe-2.0` $0.20/hour | Same, $0.10/hour | `grok-4.7` $2 / $6 | Same | [Open](https://docs.x.ai/developers/pricing) |
| DeepSeek (translation and minutes only) | None | None | `deepseek-flash` ¥2 / ¥8 at peak, half price at other times | Same | [Open](https://api-docs.deepseek.com/zh-cn/quick_start/pricing) |

Mistral's pricing page no longer lists the second-generation model behind `voxtral-mini-latest`, so its price here comes from the [launch post](https://mistral.ai/news/voxtral-transcribe-2). That model retires on April 30, 2027. The third generation costs $0.0035/min, which adds about $0.05 to a one-hour call.

</details>

For other providers and what each one receives, see [Choosing Speech Recognition and Translation Services](services.en.md).
