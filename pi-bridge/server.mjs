#!/usr/bin/env node
/**
 * pi-bridge — HTTP server wrapping @mariozechner/pi-ai
 * Provides unified multi-provider LLM API for Hemory Vault.
 */

import { createServer } from "node:http";
import { readFile, watch, access, mkdir } from "node:fs/promises";
import { join, resolve, normalize, relative } from "node:path";
import { getModel, complete, stream as piStream } from "@mariozechner/pi-ai";
import { ProxyAgent, setGlobalDispatcher, Agent } from "undici";

// Per-provider proxy support: switch global dispatcher before each LLM call
const _noProxyAgent = new Agent();
let _currentDispatcher = null;

function applyProviderProxy(providerConf) {
  const proxyUrl = providerConf.proxy_env
    ? process.env[providerConf.proxy_env] || ""
    : providerConf.proxy || "";
  if (proxyUrl) {
    if (_currentDispatcher !== proxyUrl) {
      setGlobalDispatcher(new ProxyAgent(proxyUrl));
      _currentDispatcher = proxyUrl;
    }
  } else {
    if (_currentDispatcher !== null) {
      setGlobalDispatcher(_noProxyAgent);
      _currentDispatcher = null;
    }
  }
}

// --- Node.js version check ---
const [major] = process.versions.node.split(".").map(Number);
if (major < 20) {
  console.error(`pi-bridge requires Node.js >= 20.0.0, got ${process.version}`);
  process.exit(1);
}

// --- Configuration ---
const PORT = parseInt(process.env.PI_BRIDGE_PORT || "3100", 10);
const CONFIG_DIR = process.env.PI_BRIDGE_CONFIG_DIR || join(process.env.HOME || "~", ".hemory", "vault", ".pi-bridge");
const PROVIDERS_PATH = join(CONFIG_DIR, "providers.json");
const PROMPTS_DIR = join(CONFIG_DIR, "prompts");

let config = { providers: {}, routing: { default: null, fallback_chain: [] }, agent: { max_iterations: 10 } };

// --- Config loading ---

async function loadConfig() {
  try {
    const raw = await readFile(PROVIDERS_PATH, "utf-8");
    const parsed = JSON.parse(raw);
    config = {
      providers: parsed.providers || {},
      routing: parsed.routing || { default: null, fallback_chain: [] },
      agent: parsed.agent || { max_iterations: 10 },
    };
    console.log(`[pi-bridge] Config loaded: ${Object.keys(config.providers).join(", ") || "(no providers)"}`);
  } catch (err) {
    if (err.code === "ENOENT") {
      console.warn("[pi-bridge] WARNING: providers.json not found, using defaults");
    } else {
      console.error("[pi-bridge] Failed to load config:", err.message);
    }
  }
}

function watchConfig() {
  try {
    const watcher = watch(PROVIDERS_PATH);
    (async () => {
      for await (const event of watcher) {
        if (event.eventType === "change") {
          console.log("[pi-bridge] providers.json changed, reloading...");
          await loadConfig();
        }
      }
    })().catch(() => {});
  } catch {
    // File doesn't exist yet, skip watching
  }
}

// --- Prompt file loading ---

async function loadPrompt(promptId) {
  const path = join(PROMPTS_DIR, `${promptId}.md`);
  return readFile(path, "utf-8");
}

// --- Provider → pi-ai model resolution ---

function resolveApiKey(providerConf) {
  if (providerConf.api_key_env) {
    const key = process.env[providerConf.api_key_env];
    if (!key) return { error: `Environment variable ${providerConf.api_key_env} is not set` };
    return { key };
  }
  return { key: providerConf.api_key || "dummy" };
}

function resolveModel(providerName, modelId) {
  const providerConf = config.providers[providerName];
  if (!providerConf) {
    return { error: `Provider "${providerName}" not configured. Available: ${Object.keys(config.providers).join(", ")}` };
  }

  const { key, error } = resolveApiKey(providerConf);
  if (error) return { error };

  const finalModel = modelId || providerConf.default_model;
  if (!finalModel) {
    return { error: `No model specified and no default_model for provider "${providerName}"` };
  }

  // Map provider names to pi-ai provider identifiers
  const piProvider = providerConf.pi_provider || providerName;

  try {
    let model;
    // Resolve effective base_url: explicit config > env var > none
    const effectiveBaseUrl = providerConf.base_url
      || (providerConf.base_url_env && process.env[providerConf.base_url_env]) 
      || "";

    if (effectiveBaseUrl) {
      // Custom endpoint (OpenAI-compatible proxy, Ollama, etc.)
      const url = effectiveBaseUrl.replace(/\/+$/, "");
      model = {
        id: finalModel,
        name: finalModel,
        api: providerConf.api || "openai-completions",
        provider: piProvider,
        baseUrl: url,
        reasoning: false,
        input: ["text"],
        cost: { input: 0, output: 0, cacheRead: 0, cacheWrite: 0 },
        contextWindow: providerConf.max_input || 1048576,
        maxTokens: providerConf.max_output || 8192,
      };
    } else {
      try {
        model = getModel(piProvider, finalModel);
      } catch {
        // Model not in pi-ai registry — construct a fallback model descriptor
        const apiMap = { google: "google-generative-ai", openrouter: "openai-completions", anthropic: "anthropic-messages" };
        const baseUrlMap = { google: "https://generativelanguage.googleapis.com/v1beta", openrouter: "https://openrouter.ai/api/v1" };
        model = {
          id: finalModel,
          name: finalModel,
          api: apiMap[piProvider] || "openai-completions",
          provider: piProvider,
          baseUrl: baseUrlMap[piProvider] || "",
          reasoning: false,
          input: ["text"],
          cost: { input: 0, output: 0, cacheRead: 0, cacheWrite: 0 },
          contextWindow: providerConf.max_input || 1048576,
          maxTokens: providerConf.max_output || 8192,
        };
      }
    }
    console.log(`[pi-bridge] resolveModel: id=${model.id} api=${model.api} baseUrl=${model.baseUrl} provider=${model.provider}`);
    return { model, apiKey: key };
  } catch (err) {
    return { error: `Failed to resolve model: ${err.message}` };
  }
}

// --- HTTP helpers ---

function sendJson(res, status, body) {
  res.writeHead(status, { "Content-Type": "application/json" });
  res.end(JSON.stringify(body));
}

async function readBody(req) {
  const chunks = [];
  for await (const chunk of req) chunks.push(chunk);
  return JSON.parse(Buffer.concat(chunks).toString());
}

async function resolveSystemPrompt(body) {
  if (body.system_prompt) return body.system_prompt;
  if (body.prompt_id) {
    try {
      return await loadPrompt(body.prompt_id);
    } catch {
      return { error: `Prompt file not found: ${body.prompt_id}.md` };
    }
  }
  return undefined;
}

/**
 * Resolve model_tier to a concrete model ID for a given provider.
 * model_tier is looked up from config.routing.model_tiers.
 * Returns the model ID string, or null if tier not found.
 */
function resolveModelTier(tierName, providerName) {
  const tiers = config.routing?.model_tiers;
  if (!tiers || !tiers[tierName]) return null;
  return tiers[tierName][providerName] || null;
}

/**
 * Resolve the effective model ID from body: model > model_tier > provider default.
 */
function resolveEffectiveModel(body, providerName) {
  if (body.model) return body.model;
  if (body.model_tier) {
    const tiered = resolveModelTier(body.model_tier, providerName);
    if (tiered) return tiered;
  }
  return null; // will fall through to provider default_model
}

// --- Route handlers ---

function handleHealth(_req, res) {
  sendJson(res, 200, {
    status: "ok",
    providers: Object.keys(config.providers),
  });
}

function handleModels(_req, res) {
  const providers = Object.entries(config.providers).map(([name, conf]) => ({
    name,
    default_model: conf.default_model,
    models: [conf.default_model].filter(Boolean),
    api_type: conf.api_type || conf.pi_provider || name,
  }));
  sendJson(res, 200, { providers });
}

async function handleComplete(req, res) {
  let body;
  try {
    body = await readBody(req);
  } catch {
    return sendJson(res, 400, { error: "Invalid JSON body" });
  }

  const providerName = body.provider || config.routing.default;
  if (!providerName) {
    return sendJson(res, 422, { error: "No provider specified and no default configured" });
  }

  const systemPrompt = await resolveSystemPrompt(body);
  if (systemPrompt && systemPrompt.error) {
    return sendJson(res, 422, { error: systemPrompt.error });
  }

  // Try with fallback chain
  const providers = [providerName, ...(body.provider ? [] : (config.routing.fallback_chain || []).filter(p => p !== providerName))];
  let lastError = null;

  for (const pName of providers) {
    const effectiveModel = resolveEffectiveModel(body, pName);
    const resolved = resolveModel(pName, effectiveModel);
    if (resolved.error) {
      lastError = resolved.error;
      console.warn(`[pi-bridge] complete: provider=${pName} model=${effectiveModel} → ${resolved.error}`);
      continue;
    }

    console.log(`[pi-bridge] complete: provider=${pName} model=${resolved.model.id} tier=${body.model_tier || "-"} prompt_id=${body.prompt_id || "-"} msgs=${(body.messages || []).length}`);

    try {
      const context = {
        systemPrompt: systemPrompt || undefined,
        messages: (body.messages || []).map(m => ({
          role: m.role,
          content: m.content,
          timestamp: Date.now(),
        })),
      };

      const options = {
        apiKey: resolved.apiKey,
        temperature: body.temperature,
        maxTokens: body.max_tokens,
      };

      applyProviderProxy(config.providers[pName] || {});
      const response = await complete(resolved.model, context, options);

      // Treat error/aborted/safety stopReason as provider failure → trigger fallback
      const stopReason = response.stopReason || "unknown";
      if (stopReason === "error" || stopReason === "aborted") {
        const errMsg = response.errorMessage || "unknown error";
        console.error(`[pi-bridge] Provider ${pName} returned error: ${errMsg}`);
        lastError = errMsg;
        continue;
      }

      let content = "";
      let usage = { prompt_tokens: 0, completion_tokens: 0, total_tokens: 0 };

      if (response.content) {
        for (const block of response.content) {
          if (block.type === "text") content += block.text;
        }
      }
      if (response.usage) {
        usage = {
          prompt_tokens: response.usage.input || 0,
          completion_tokens: response.usage.output || 0,
          total_tokens: response.usage.totalTokens || ((response.usage.input || 0) + (response.usage.output || 0)),
        };
      }

      // Empty content with non-standard stopReason likely means safety filter or model refusal
      if (!content && stopReason !== "stop" && stopReason !== "end_turn") {
        console.error(`[pi-bridge] Provider ${pName} returned empty content with stopReason=${stopReason}`);
        lastError = `Provider returned empty content (stopReason=${stopReason})`;
        continue;
      }

      // Map stopReason to finish_reason
      const finishReason = stopReason === "end_turn" ? "stop" : stopReason;

      console.log(`[pi-bridge] complete done: provider=${pName} model=${resolved.model.id} stopReason=${stopReason} content_len=${content.length} tokens=${usage.total_tokens} (in=${usage.prompt_tokens} out=${usage.completion_tokens})`);

      return sendJson(res, 200, {
        content,
        model: resolved.model.id,
        provider: pName,
        usage,
        finish_reason: finishReason,
      });
    } catch (err) {
      lastError = err.message;
      console.error(`[pi-bridge] Provider ${pName} failed:`, err.message);
      continue;
    }
  }

  sendJson(res, 502, { error: lastError || "All providers failed", provider: providerName, retryable: true });
}

async function handleStream(req, res) {
  let body;
  try {
    body = await readBody(req);
  } catch {
    return sendJson(res, 400, { error: "Invalid JSON body" });
  }

  const providerName = body.provider || config.routing.default;
  if (!providerName) {
    return sendJson(res, 422, { error: "No provider specified and no default configured" });
  }

  const systemPrompt = await resolveSystemPrompt(body);
  if (systemPrompt && systemPrompt.error) {
    return sendJson(res, 422, { error: systemPrompt.error });
  }

  const resolved = resolveModel(providerName, resolveEffectiveModel(body, providerName));
  if (resolved.error) {
    const status = resolved.error.includes("not configured") ? 422 : 500;
    return sendJson(res, status, { error: resolved.error });
  }

  try {
    const context = {
      systemPrompt: systemPrompt || undefined,
      messages: (body.messages || []).map(m => ({
        role: m.role,
        content: m.content,
        timestamp: Date.now(),
      })),
    };

    const options = {
      apiKey: resolved.apiKey,
      temperature: body.temperature,
      maxTokens: body.max_tokens,
    };

    res.writeHead(200, {
      "Content-Type": "text/event-stream",
      "Cache-Control": "no-cache",
      Connection: "keep-alive",
    });

    applyProviderProxy(config.providers[providerName] || {});
    const s = piStream(resolved.model, context, options);
    for await (const event of s) {
      if (event.type === "text_delta") {
        res.write(`data: ${JSON.stringify({ delta: event.text, type: "text_delta" })}\n\n`);
      }
    }
    res.write(`data: ${JSON.stringify({ type: "done" })}\n\n`);
    res.end();
  } catch (err) {
    if (!res.headersSent) {
      sendJson(res, 502, { error: err.message, provider: providerName, retryable: true });
    } else {
      res.write(`data: ${JSON.stringify({ type: "error", error: err.message })}\n\n`);
      res.end();
    }
  }
}

async function handleAgentRun(req, res) {
  let body;
  try {
    body = await readBody(req);
  } catch {
    return sendJson(res, 400, { error: "Invalid JSON body" });
  }

  const providerName = body.provider || config.routing.default;
  if (!providerName) {
    return sendJson(res, 422, { error: "No provider specified and no default configured" });
  }

  const systemPrompt = await resolveSystemPrompt(body);
  if (systemPrompt && systemPrompt.error) {
    return sendJson(res, 422, { error: systemPrompt.error });
  }

  const resolved = resolveModel(providerName, resolveEffectiveModel(body, providerName));
  if (resolved.error) {
    return sendJson(res, 422, { error: resolved.error });
  }

  const maxIterations = body.max_iterations || config.agent.max_iterations || 10;
  const vaultDataPath = body.vault_data_path || CONFIG_DIR.replace("/.pi-bridge", "");
  const tools = body.tools || [];
  const steps = [];
  let totalUsage = { prompt_tokens: 0, completion_tokens: 0, total_tokens: 0 };

  // Build initial messages
  const messages = [
    { role: "user", content: body.input || "", timestamp: Date.now() },
  ];

  try {
    for (let iteration = 0; iteration < maxIterations; iteration++) {
      const context = {
        systemPrompt: systemPrompt || undefined,
        messages: messages.map(m => ({ role: m.role, content: m.content, timestamp: m.timestamp || Date.now() })),
      };

      applyProviderProxy(config.providers[providerName] || {});
      const response = await complete(resolved.model, context, {
        apiKey: resolved.apiKey,
        temperature: body.temperature,
        maxTokens: body.max_tokens,
        tools: tools.length > 0 ? tools : undefined,
      });

      // Accumulate usage
      if (response.usage) {
        totalUsage.prompt_tokens += response.usage.inputTokens || 0;
        totalUsage.completion_tokens += response.usage.outputTokens || 0;
        totalUsage.total_tokens += (response.usage.inputTokens || 0) + (response.usage.outputTokens || 0);
      }

      // Check for tool calls
      const toolCalls = [];
      let textContent = "";
      for (const block of (response.content || [])) {
        if (block.type === "text") textContent += block.text;
        if (block.type === "tool_call" || block.type === "toolCall") {
          toolCalls.push({ name: block.name, args: block.args || block.input });
        }
      }

      if (toolCalls.length === 0) {
        steps.push({ iteration, tool_calls: [], usage: response.usage });
        return sendJson(res, 200, {
          status: "completed",
          output: textContent,
          steps,
          total_usage: totalUsage,
        });
      }

      // Execute tool calls
      const toolResults = [];
      for (const tc of toolCalls) {
        const result = await executeBuiltinTool(tc.name, tc.args, vaultDataPath);
        toolResults.push({ name: tc.name, result });
      }

      steps.push({ iteration, tool_calls: toolCalls, usage: response.usage });

      // Append assistant message and tool results
      messages.push({ role: "assistant", content: textContent || JSON.stringify(toolCalls), timestamp: Date.now() });
      messages.push({ role: "user", content: toolResults.map(r => `[Tool ${r.name}]: ${r.result}`).join("\n"), timestamp: Date.now() });
    }

    sendJson(res, 200, {
      status: "max_iterations",
      output: "Agent reached maximum iterations",
      steps,
      total_usage: totalUsage,
    });
  } catch (err) {
    sendJson(res, 502, { error: err.message, provider: providerName, retryable: true });
  }
}

// --- Built-in tools ---

function safePath(basePath, requestedPath) {
  const resolved = resolve(basePath, requestedPath);
  const rel = relative(basePath, resolved);
  if (rel.startsWith("..") || resolve(basePath, rel) !== resolved) {
    throw new Error("Path traversal detected: access denied");
  }
  return resolved;
}

async function executeBuiltinTool(name, args, vaultDataPath) {
  switch (name) {
    case "read_file": {
      const filePath = safePath(vaultDataPath, args.path);
      try {
        return await readFile(filePath, "utf-8");
      } catch (err) {
        return `Error reading file: ${err.message}`;
      }
    }
    case "write_file": {
      const filePath = safePath(vaultDataPath, args.path);
      const { writeFile: wf } = await import("node:fs/promises");
      const { dirname } = await import("node:path");
      try {
        await mkdir(dirname(filePath), { recursive: true });
        await wf(filePath, args.content, "utf-8");
        return "File written successfully";
      } catch (err) {
        return `Error writing file: ${err.message}`;
      }
    }
    default:
      return `Unknown tool: ${name}`;
  }
}

async function handleImageGenerate(req, res) {
  let body;
  try {
    body = await readBody(req);
  } catch {
    return sendJson(res, 400, { error: "Invalid JSON body" });
  }

  const imageProvider = config.routing?.image;
  if (!imageProvider || !config.providers[imageProvider]) {
    return sendJson(res, 422, { error: "Image generation not configured. Set routing.image in providers.json" });
  }

  // Image generation is provider-specific; for now return 501
  sendJson(res, 501, { error: "Image generation not yet implemented for this provider" });
}

async function handleConfigReload(_req, res) {
  await loadConfig();
  sendJson(res, 200, {
    ok: true,
    providers_loaded: Object.keys(config.providers),
  });
}

// --- HTTP Router ---

const routes = {
  "GET /health": handleHealth,
  "GET /v1/models": handleModels,
  "POST /v1/complete": handleComplete,
  "POST /v1/stream": handleStream,
  "POST /v1/agent/run": handleAgentRun,
  "POST /v1/image/generate": handleImageGenerate,
  "POST /v1/config/reload": handleConfigReload,
};

const server = createServer(async (req, res) => {
  const key = `${req.method} ${req.url?.split("?")[0]}`;
  const handler = routes[key];
  const start = Date.now();

  if (handler) {
    try {
      await handler(req, res);
    } catch (err) {
      console.error(`[pi-bridge] Unhandled error on ${key}:`, err);
      if (!res.headersSent) {
        sendJson(res, 500, { error: "Internal server error" });
      }
    }
  } else {
    sendJson(res, 404, { error: `Not found: ${req.method} ${req.url}` });
  }

  const elapsed = Date.now() - start;
  const status = res.statusCode;
  if (key !== "GET /health") {
    console.log(`[pi-bridge] ${req.method} ${req.url} → ${status} (${elapsed}ms)`);
  }
});

// --- Graceful shutdown ---
let shutdownTimer = null;
function shutdown() {
  console.log("[pi-bridge] Shutting down...");
  server.close(() => {
    console.log("[pi-bridge] Server closed");
    process.exit(0);
  });
  shutdownTimer = setTimeout(() => {
    console.error("[pi-bridge] Forced shutdown after 10s timeout");
    process.exit(1);
  }, 10000);
}
process.on("SIGTERM", shutdown);
process.on("SIGINT", shutdown);

// --- Startup ---
await loadConfig();
watchConfig();

server.listen(PORT, () => {
  console.log(`[pi-bridge] Listening on port ${PORT}`);
  console.log(`[pi-bridge] Config dir: ${CONFIG_DIR}`);
});
