// Voice capture: what was said becomes one or more tasks, each read by quick add afterwards.
// Mirrors ios/Shared/VoiceTasks.swift; cases in shared/test-cases/voice-tasks.json.
const OrbitVoiceTasks = (() => {
  // Words that start a new task when they join two ("…bread then email Sam").
  const JOINS = /\s*(?:,\s*)?\b(?:and then|and also|after that|next task|new task|then|also|plus)\b,?\s*/gi;
  const OPENER =
    /^(?:(?:and|so|um+|uh+|er+|okay|ok|oh|well|also|then|plus)\b[,.]?\s*|(?:i (?:need|have|want|got) to|i've got to|i gotta|i should|i must|i'll need to|we need to|remind me to|don't forget to|remember to|please)\s+)/i;
  const escape = (text) => text.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");

  function tidy(text) {
    let piece = text
      // "10 PM" or "10 p.m." from speech reads like "10 pm" typed, which quick add already knows.
      .replace(/(\d)\s?([ap])\.?\s?m\b\.?/gi, (_, digit, letter) => `${digit} ${letter.toLowerCase()}m`)
      .replace(/\s+/g, " ")
      .trim();
    for (let before = ""; before !== piece; ) {
      before = piece;
      piece = piece.replace(OPENER, "").trim();
    }
    piece = piece.replace(/[\s,.!?;:]+$/, "").replace(/\s+please$/i, "");
    return piece;
  }

  // A category the person already has, named in the piece: "in Work", "for home", "to my Errands list",
  // or "For work, …" at the start. The longest matching name wins.
  function category(text, categories) {
    const names = [...categories].sort((a, b) => b.length - a.length);
    for (const name of names) {
      const n = escape(name);
      const first = new RegExp(`^(?:for|in)\\s+(?:my\\s+|the\\s+)?${n}(?:\\s+(?:list|category))?\\s*[,:]?\\s+`, "i");
      if (first.test(text)) return { text: text.replace(first, ""), category: name };
      const within = new RegExp(
        `\\s+(?:(?:in|for|under)\\s+(?:my\\s+|the\\s+)?${n}(?:\\s+(?:list|category))?|(?:to|into|on|onto)\\s+(?:my\\s+|the\\s+)?${n}\\s+(?:list|category))(?=\\s|$)`,
        "i",
      );
      if (within.test(text)) return { text: text.replace(within, "").trim(), category: name };
    }
    return { text, category: null };
  }

  function split(transcript, categories = []) {
    return transcript
      .split(/[.!?;]+(?=\s|$)/)
      .flatMap((sentence) => sentence.split(JOINS))
      .map(tidy)
      .filter((piece) => piece.length > 1)
      .map((piece) => {
        const found = category(piece, categories);
        const text = tidy(found.text);
        return { text: text.charAt(0).toUpperCase() + text.slice(1), category: found.category };
      })
      .filter((task) => task.text.length > 1);
  }

  return { split };
})();
if (typeof module !== "undefined") module.exports = OrbitVoiceTasks;
