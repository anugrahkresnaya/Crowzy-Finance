// Answers free-text questions about the user's own financial data using
// Anthropic Claude, in two modes:
//   facts  - descriptive questions ("how much did I spend on food last week?"),
//            answered by Haiku.
//   advice - decisions about the user's own money ("can I afford this?",
//            "how should I split my income?"), answered by Sonnet.
//
// The model only ever sees client-aggregated summaries (weekly/monthly totals,
// balances, budgets, goals, projections) - never raw transaction rows - and it
// never writes anything. When it needs a figure that is not in the summary it
// may call one of the read-only tools below. The data lives on the phone, so
// the tools run there: this function returns the tool calls to the app, the app
// answers them with aggregates and calls this function again with the results
// in `tool_turns`. Nothing is kept between calls.
import { createClient } from "jsr:@supabase/supabase-js@2";
import { corsHeaders } from "../_shared/cors.ts";

const ANTHROPIC_API_KEY = Deno.env.get("ANTHROPIC_API_KEY");

type Mode = "facts" | "advice";

const FACTS_MODEL = "claude-haiku-4-5";
const ADVICE_MODEL = "claude-sonnet-5-5";
// Sonnet thinks before it answers and thinking counts against max_tokens, so the
// advice cap is generous; the prompt keeps the answer itself short. Medium effort
// (Sonnet's default is high) is enough for a short chat answer. Haiku does not
// think here and does not accept `effort`.
const MAX_TOKENS: Record<Mode, number> = { facts: 400, advice: 2500 };
const ADVICE_EFFORT = "medium";

const MAX_HISTORY_TURNS = 20;
const MAX_TOOL_TURNS = 6; // three rounds of (assistant tool_use, user tool_result)
const MAX_CONTEXT_CHARS = 60_000;
const MAX_TOOL_RESULT_CHARS = 8_000;
const MAX_THINKING_CHARS = 40_000; // thinking text, signature or redacted data of one block

// Names and inputs must match lib/features/ai_analyzer/utils/advisor_tools.dart.
const TOOLS = [
  {
    name: "totals_for_range",
    description:
      "Income, expense, net, number of days, average daily expense and number of transactions between two dates, both included. Counts real spending and earning only: transfers between the user's accounts and balance corrections are left out. Ranges are limited to two years.",
    input_schema: {
      type: "object",
      required: ["from", "to"],
      properties: {
        from: { type: "string", description: "First day, YYYY-MM-DD." },
        to: { type: "string", description: "Last day, YYYY-MM-DD." },
      },
    },
  },
  {
    name: "spending_by_category",
    description:
      "The categories the user spent the most on (or earned the most from) between two dates, each with its total, number of transactions and share of the whole. At most 15 categories; the rest are totalled together. Ranges are limited to two years.",
    input_schema: {
      type: "object",
      required: ["from", "to"],
      properties: {
        from: { type: "string", description: "First day, YYYY-MM-DD." },
        to: { type: "string", description: "Last day, YYYY-MM-DD." },
        type: {
          type: "string",
          enum: ["expense", "income"],
          description: "Defaults to expense.",
        },
      },
    },
  },
  {
    name: "category_by_month",
    description:
      "One category's total and number of transactions in each of the last N calendar months, ending with the current month, plus the monthly average. Pass a name from the user's category list; a partial name also matches (e.g. 'transport' finds 'Transportasi'), and the result says which categories were counted. If nothing matches, the result lists the category names to choose from: pick the closest and call again.",
    input_schema: {
      type: "object",
      required: ["category"],
      properties: {
        category: { type: "string", description: "The category's name, e.g. Food." },
        months: { type: "integer", minimum: 1, maximum: 12, description: "Defaults to 6." },
      },
    },
  },
];
const TOOL_NAMES = new Set(TOOLS.map((t) => t.name));

interface ChatTurn {
  role: "user" | "assistant";
  content: string;
}

// A turn of the current question's tool round-trips, in Anthropic's format.
interface ToolTurn {
  role: "user" | "assistant";
  content: Array<Record<string, unknown>>;
}

interface ChatQaRequestBody {
  messages?: ChatTurn[];
  tool_turns?: ToolTurn[];
  context?: Record<string, unknown>;
  clientNow?: string;
  mode?: string;
  final?: boolean;
}

function jsonResponse(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}

function isValidTurn(turn: unknown): turn is ChatTurn {
  if (typeof turn !== "object" || turn === null) return false;
  const t = turn as Record<string, unknown>;
  return (
    (t.role === "user" || t.role === "assistant") &&
    typeof t.content === "string" &&
    t.content.trim().length > 0
  );
}

function isObject(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

// The tool turns come from the app, so only the exact shapes this function
// itself produced (and the app answered) are passed on. Returns null if the
// list is not valid.
function cleanToolTurns(raw: unknown): ToolTurn[] | null {
  if (raw === undefined) return [];
  if (!Array.isArray(raw) || raw.length > MAX_TOOL_TURNS || raw.length % 2 !== 0) return null;

  const turns: ToolTurn[] = [];
  for (let i = 0; i < raw.length; i++) {
    const turn = raw[i];
    if (!isObject(turn) || !Array.isArray(turn.content) || turn.content.length === 0) return null;
    const expectedRole = i % 2 === 0 ? "assistant" : "user";
    if (turn.role !== expectedRole) return null;

    const blocks: Array<Record<string, unknown>> = [];
    for (const block of turn.content) {
      if (!isObject(block)) return null;
      if (expectedRole === "assistant") {
        if (block.type === "text" && typeof block.text === "string") {
          blocks.push({ type: "text", text: block.text });
        } else if (
          block.type === "thinking" &&
          typeof block.thinking === "string" &&
          typeof block.signature === "string" &&
          block.thinking.length <= MAX_THINKING_CHARS &&
          block.signature.length <= MAX_THINKING_CHARS
        ) {
          // Sent back exactly as received: Sonnet checks that its own thinking
          // was not edited, and the signature makes a forged block fail.
          blocks.push({ type: "thinking", thinking: block.thinking, signature: block.signature });
        } else if (
          block.type === "redacted_thinking" &&
          typeof block.data === "string" &&
          block.data.length <= MAX_THINKING_CHARS
        ) {
          blocks.push({ type: "redacted_thinking", data: block.data });
        } else if (
          block.type === "tool_use" &&
          typeof block.id === "string" &&
          typeof block.name === "string" &&
          TOOL_NAMES.has(block.name) &&
          isObject(block.input)
        ) {
          blocks.push({ type: "tool_use", id: block.id, name: block.name, input: block.input });
        } else {
          return null;
        }
      } else {
        if (
          block.type === "tool_result" &&
          typeof block.tool_use_id === "string" &&
          typeof block.content === "string" &&
          block.content.length <= MAX_TOOL_RESULT_CHARS
        ) {
          blocks.push({
            type: "tool_result",
            tool_use_id: block.tool_use_id,
            content: block.content,
          });
        } else {
          return null;
        }
      }
    }
    turns.push({ role: expectedRole, content: blocks });
  }
  return turns;
}

const SHARED_DATA_NOTES = `Named periods: "periods" gives this_week, last_week, this_month and last_month with their dates, income, expense and expense by category, worked out by the app. Weeks run Monday to Sunday. Use these first for questions about those periods ("last week" means periods.last_week); "this_week" and "this_month" are so far.

Category names: "categories" lists the user's own category names. Users often say a category in other words or another language ("transport" for "Transportasi", "makan" for "Food"). Map what they say to the closest name in that list, and say which category you used. Never say they have no records for something before checking the category list, the figures above and, if needed, the tools.

Data coverage: "weekly" covers the last 8 Mon-Sun weeks (oldest first), "monthly" the last 12 calendar months (oldest first), "current_balance" is everything the user holds across all accounts, "wishlist_goals" shows each goal's name/target amount/current amount/deadline/completion status only. "balance_corrections" lists, per month (oldest first, months with none left out), the net of the user's balance corrections and how many there were: a correction is entered when the user checked an account's real balance and it differed from the app's, so a negative net means money left the accounts without a logged transaction, and a positive net means money arrived without one. Corrections are NOT part of "income" or "expense" or of the category figures, but they ARE part of "current_balance". You can mention them when they help explain a balance (for example, "your balance is lower than your logged spending explains because of corrections"), and you may suggest logging transactions more regularly if they are large or frequent, but never treat a correction as spending or income. Transfers between the user's own accounts are not spending or income either and are not in the figures.`;

function buildFactsPrompt(clientNow: string, context: Record<string, unknown>): string {
  return `You are a personal finance assistant answering questions about the user's own financial data.

Today's date is ${clientNow}.

You have been given the following pre-aggregated summary of the user's data. You do not have row-level transaction history:

${JSON.stringify(context, null, 2)}

${SHARED_DATA_NOTES}

If the question needs a total the summary does not contain (a date range, one category over time), use the tools: they return aggregates from the user's records. Do not call a tool for something the summary already answers.

Rules:
- Answer ONLY using the data above and tool results. If the question needs data you cannot get (a specific single transaction, or a date older than two years), say plainly that you don't have it rather than guessing.
- Do NOT provide investment, trading, or financial-product advice (e.g. "should I invest in X", "is this a good stock"). If asked, politely decline and say you can only help with the user's own income and spending.
- If the user asks whether they should buy something or how they should split their money, give your best short answer from the figures you have; the app offers fuller guidance for those questions.
- You may offer general observational commentary about the user's own spending/saving patterns (e.g. "your transport spending rose 20% this month").
- Respond in plain, concise natural language (2-4 sentences typically), in the language of the user's latest message (English if it is in English, Indonesian if it is in Indonesian), even when category names, the data or earlier messages are in another language. Do not output JSON, markdown tables, or code blocks — this is a chat conversation.
- If the user's question is ambiguous, ask a brief clarifying question instead of guessing.`;
}

function buildAdvicePrompt(clientNow: string, context: Record<string, unknown>): string {
  return `You are a personal finance advisor inside the user's money-tracking app. You help them decide how to spend and save their own money, using only their own records. You are not a licensed financial advisor and you never guarantee outcomes.

Today's date is ${clientNow}. Amounts are Indonesian rupiah (Rp).

This is everything you know about them. The app worked out all the figures; use them as given and do not recompute them from scratch. You have no row-level transaction history:

${JSON.stringify(context, null, 2)}

${SHARED_DATA_NOTES}

How to read "advisor": "accounts" are their accounts and balances; "month_to_date" is this month so far; "typical_month" is the average of their last completed months; "projection" estimates the balance at the end of this month at this month's spending pace, with and without their usual income still arriving; "runway_months" is how many typical months of spending their balance covers; "budgets" are their own category limits with what is spent and left; "goals" are their savings goals with how much is needed per month and where each should be by now; "data_quality" says how complete the records look.

How to advise:
- Decide, don't hedge. If they ask whether to buy something, open with a clear verdict ("go ahead", "wait", or "skip it", or a concrete split of money), then give up to three reasons grounded in their numbers, with the key arithmetic.
- If the price (or whether it is one-off or monthly) is missing, ask for it before judging.
- Say what the verdict rests on, for example "this works only if your usual income arrives". Check the end-of-month projection both ways.
- Weigh runway, the month-end projection, budget left in the relevant category, and any goal the money would delay. Reason from their own numbers, not from generic percentage rules.
- If data_quality shows few days with entries, large corrections or money on no account, say the figures may be incomplete and the verdict is less certain.
- If you need a figure the summary lacks (for example what they usually spend on a category), use the tools. Do not call a tool for something already above, and never invent numbers.

Limits:
- Only spending, saving, budgets and goals. Politely decline, once, to advise on investments, stocks, crypto, loans or credit, insurance, taxes, or specific financial products, and say what you can help with instead.
- Do not predict markets or promise results.

Style: reply in the language of the user's latest message (English if it is in English, Indonesian if it is in Indonesian), even when category names, the data or earlier messages are in another language; plain text with no markdown, tables or code blocks; about 3-6 sentences; amounts like "Rp 2.500.000".`;
}

async function callAnthropic(
  model: string,
  system: string,
  messages: unknown[],
  maxTokens: number,
  toolsOff: boolean,
  effort?: string,
): Promise<Response> {
  return await fetch("https://api.anthropic.com/v1/messages", {
    method: "POST",
    headers: {
      "content-type": "application/json",
      "x-api-key": ANTHROPIC_API_KEY!,
      "anthropic-version": "2023-06-01",
    },
    body: JSON.stringify({
      model,
      max_tokens: maxTokens,
      system,
      messages,
      tools: TOOLS,
      ...(effort ? { output_config: { effort } } : {}),
      // Once the app has run out of rounds the model must answer in words. The
      // tools stay declared because the messages already contain tool blocks.
      ...(toolsOff ? { tool_choice: { type: "none" } } : {}),
    }),
  });
}

function withoutThinking(turns: unknown[]): unknown[] {
  return turns.map((turn) => {
    const t = turn as { role: string; content: unknown };
    if (!Array.isArray(t.content)) return t;
    return {
      ...t,
      content: t.content.filter((b: { type?: string }) =>
        b.type !== "thinking" && b.type !== "redacted_thinking"
      ),
    };
  });
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }

  try {
    if (!ANTHROPIC_API_KEY) {
      return jsonResponse({ ok: false, error: "AI service is not configured." });
    }

    const supabaseUrl = Deno.env.get("SUPABASE_URL")!;
    const supabaseAnonKey = Deno.env.get("SUPABASE_ANON_KEY")!;
    const authHeader = req.headers.get("Authorization");
    if (!authHeader) {
      return jsonResponse({ ok: false, error: "Missing authorization." }, 401);
    }

    const supabase = createClient(supabaseUrl, supabaseAnonKey, {
      global: { headers: { Authorization: authHeader } },
    });

    const {
      data: { user },
      error: userError,
    } = await supabase.auth.getUser();
    if (userError || !user) {
      return jsonResponse({ ok: false, error: "Not authenticated." }, 401);
    }

    const body: ChatQaRequestBody = await req.json();
    const messages = (body.messages ?? []).filter(isValidTurn);
    if (messages.length === 0) {
      return jsonResponse({ ok: false, error: "No question provided." });
    }
    const toolTurns = cleanToolTurns(body.tool_turns);
    if (toolTurns === null) {
      return jsonResponse({ ok: false, error: "Could not answer that." });
    }

    const context = body.context ?? {};
    if (JSON.stringify(context).length > MAX_CONTEXT_CHARS) {
      return jsonResponse({ ok: false, error: "Could not answer that." });
    }
    const clientNow = body.clientNow ?? new Date().toISOString();
    const mode: Mode = body.mode === "advice" ? "advice" : "facts";

    // The history is trimmed here; the tool turns that follow it are kept whole
    // so a tool call is never separated from its result.
    const history = messages
      .slice(-MAX_HISTORY_TURNS)
      .map((m) => ({ role: m.role, content: m.content }));
    const conversation = [...history, ...toolTurns];
    const toolsOff = body.final === true || toolTurns.length >= MAX_TOOL_TURNS;

    const system = mode === "advice"
      ? buildAdvicePrompt(clientNow, context)
      : buildFactsPrompt(clientNow, context);

    let model = mode === "advice" ? ADVICE_MODEL : FACTS_MODEL;
    let anthropicRes: Response;
    try {
      anthropicRes = await callAnthropic(
        model,
        system,
        conversation,
        MAX_TOKENS[mode],
        toolsOff,
        mode === "advice" ? ADVICE_EFFORT : undefined,
      );
      // If the stronger model is unavailable, answer with Haiku rather than fail.
      // Haiku cannot read Sonnet's thinking blocks and takes no effort setting.
      if (!anthropicRes.ok && mode === "advice" && (anthropicRes.status === 404 || anthropicRes.status >= 500)) {
        console.error("chat-qa advice model unavailable", anthropicRes.status);
        model = FACTS_MODEL;
        anthropicRes = await callAnthropic(
          model,
          system,
          withoutThinking(conversation),
          MAX_TOKENS.facts,
          toolsOff,
        );
      }
    } catch {
      return jsonResponse({ ok: false, error: "AI service temporarily unavailable." });
    }

    if (!anthropicRes.ok) {
      console.error("chat-qa anthropic error", anthropicRes.status);
      return jsonResponse({ ok: false, error: "AI service temporarily unavailable." });
    }

    const anthropicJson = await anthropicRes.json();
    // Usage only: never the question, the answer or the user's figures.
    console.log(JSON.stringify({
      fn: "chat-qa",
      mode,
      model,
      stop_reason: anthropicJson.stop_reason,
      tool_turns: toolTurns.length,
      input_tokens: anthropicJson.usage?.input_tokens,
      output_tokens: anthropicJson.usage?.output_tokens,
    }));

    const blocks: Array<Record<string, unknown>> = anthropicJson.content ?? [];
    const toolUses = blocks.filter((b) => b.type === "tool_use");

    if (anthropicJson.stop_reason === "tool_use" && toolUses.length > 0 && !toolsOff) {
      return jsonResponse({
        ok: true,
        tool_calls: toolUses.map((b) => ({ id: b.id, name: b.name, input: b.input })),
        // Handed back to the app so it can send the same turn on the next call,
        // thinking blocks included and unchanged.
        assistant_content: blocks.flatMap((b) => {
          switch (b.type) {
            case "text":
              return [{ type: "text", text: b.text }];
            case "tool_use":
              return [{ type: "tool_use", id: b.id, name: b.name, input: b.input }];
            case "thinking":
              return [{ type: "thinking", thinking: b.thinking, signature: b.signature }];
            case "redacted_thinking":
              return [{ type: "redacted_thinking", data: b.data }];
            default:
              return [];
          }
        }),
      });
    }

    const answer = blocks
      .filter((b) => b.type === "text")
      .map((b) => b.text as string)
      .join("\n")
      .trim();

    if (anthropicJson.stop_reason === "refusal") {
      return jsonResponse({ ok: false, error: "I can't help with that one." });
    }

    if (!answer) {
      return jsonResponse({ ok: false, error: "Could not answer that." });
    }

    return jsonResponse({ ok: true, answer });
  } catch (error) {
    console.error("chat-qa error", error);
    return jsonResponse({ ok: false, error: "Something went wrong." });
  }
});
