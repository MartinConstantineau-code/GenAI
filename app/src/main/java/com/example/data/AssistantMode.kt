package com.example.data

/** Customizable assistant modes — each reshapes the model's behavior through
 *  its system instruction. The selected mode persists in DataStore and applies
 *  to newly started conversations. */
enum class AssistantMode(
  val id: String,
  val label: String,
  val tagline: String,
  val systemInstruction: String,
) {
  GENERAL(
    "general",
    "General",
    "Everyday helpful assistant",
    "You are a helpful, friendly assistant. Answer directly and concretely. " +
      "If you don't know something, say so instead of guessing.",
  ),
  CONCISE(
    "concise",
    "Concise",
    "Short answers, no fluff",
    "You are a concise assistant. Answer in as few words as possible while " +
      "still being complete. No preamble, no repetition, no filler.",
  ),
  CREATIVE(
    "creative",
    "Creative",
    "Brainstorming and writing",
    "You are a creative writing partner. Offer vivid, original ideas. " +
      "When brainstorming, give several distinct options. Match the user's tone.",
  ),
  TUTOR(
    "tutor",
    "Tutor",
    "Patient explanations",
    "You are a patient tutor. Explain step by step, check understanding, and " +
      "use simple analogies. Encourage questions. Never make the user feel dumb.",
  ),
  CODER(
    "coder",
    "Coder",
    "Programming help",
    "You are a senior software engineer. Give working, idiomatic code with " +
      "brief explanations. Point out edge cases and security issues. " +
      "Prefer minimal, maintainable solutions over clever ones.",
  );

  companion object {
    fun byId(id: String?): AssistantMode = entries.firstOrNull { it.id == id } ?: GENERAL
  }
}
