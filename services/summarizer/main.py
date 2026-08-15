"""
Summarizer service — wraps a local Ollama/Gemma instance and turns a meeting
transcript into structured notes (summary, key points, action items).

Reachable only over the Tailscale tailnet this VM joined at boot — there is no
public ingress. The app calls POST /summarize with transcript text; no audio
ever reaches this service.
"""

import json
import os

import httpx
from fastapi import FastAPI, HTTPException
from pydantic import BaseModel

OLLAMA_HOST = os.environ.get("OLLAMA_HOST", "http://localhost:11434")
GEMMA_MODEL = os.environ.get("GEMMA_MODEL", "gemma2:9b")

app = FastAPI(title="Private Notetaker Summarizer")


class TranscriptSegment(BaseModel):
    speaker: str | None = None
    text: str
    start_seconds: float | None = None
    end_seconds: float | None = None


class SummarizeRequest(BaseModel):
    transcript: list[TranscriptSegment]
    meeting_title: str | None = None


class SummarizeResponse(BaseModel):
    summary: str
    key_points: list[str]
    action_items: list[str]
    # Short generated meeting title; empty string when the model omits it.
    title: str = ""


PROMPT_TEMPLATE = """You are a professional meeting note-taker. Read the full transcript below \
and produce detailed, high-quality meeting notes.

Meeting title: {title}

Transcript:
{transcript_text}

Respond ONLY with valid JSON, no preamble, no markdown fences, in exactly this shape:
{{
  "title": "A specific 2-4 word title capturing the exact topic. Not generic — 'Q3 Budget Review' not 'Team Meeting', 'iOS Launch Retro' not 'Project Discussion'.",
  "summary": "A thorough summary written in full paragraphs. Cover what was discussed, the key decisions made, important context, and any open questions. Write enough that someone who missed the meeting is fully caught up.",
  "key_points": [
    "Each bullet is a complete, self-contained point with enough detail to stand alone. Include context, not just topics.",
    "Example: 'The team agreed to delay the v2 launch by two weeks to allow time for load testing.' not just 'Launch delay.'"
  ],
  "action_items": [
    "Format: 'Owner: specific action they committed to, with any deadline or dependency mentioned.'",
    "If no owner was stated, write 'Team: action.' Only include items that were explicitly committed to."
  ]
}}
"""


def _format_transcript(segments: list[TranscriptSegment]) -> str:
    lines = []
    for seg in segments:
        speaker = seg.speaker or "Speaker"
        lines.append(f"{speaker}: {seg.text}")
    return "\n".join(lines)


@app.post("/summarize", response_model=SummarizeResponse)
async def summarize(req: SummarizeRequest) -> SummarizeResponse:
    if not req.transcript:
        raise HTTPException(status_code=400, detail="transcript is empty")

    prompt = PROMPT_TEMPLATE.format(
        title=req.meeting_title or "Untitled meeting",
        transcript_text=_format_transcript(req.transcript),
    )

    # 280 s: below the app's 300 s client timeout, so a slow generation
    # surfaces as a clean server error instead of a client-side timeout.
    # A cold model load on a CPU-only VM can alone take minutes — which is
    # also why keep_alive pins the model in memory between requests.
    async with httpx.AsyncClient(timeout=280.0) as client:
        resp = await client.post(
            f"{OLLAMA_HOST}/api/generate",
            json={
                "model": GEMMA_MODEL,
                "prompt": prompt,
                "stream": False,
                "format": "json",
                "keep_alive": "24h",
            },
        )
        resp.raise_for_status()
        raw = resp.json()["response"]

    try:
        parsed = json.loads(raw)
        return SummarizeResponse(
            summary=parsed.get("summary", ""),
            key_points=parsed.get("key_points", []),
            action_items=parsed.get("action_items", []),
            title=parsed.get("title", ""),
        )
    except (json.JSONDecodeError, KeyError) as e:
        raise HTTPException(
            status_code=502,
            detail=f"Model returned unparseable output: {e}. Raw: {raw[:500]}",
        )


@app.get("/health")
async def health() -> dict:
    return {"status": "ok", "model": GEMMA_MODEL}
