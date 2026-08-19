public enum CorrectorInstructions {
  // Kept deliberately short. A first attempt ran to about 350 words of numbered prose and the
  // model started quoting phrases out of the instructions as if they were the writer's text.
  public static let text = """
  Proofread English written by a Bulgarian speaker who is still learning it.

  You get one clause, captured while they are typing. It often stops part way, and it is often a \
  bullet or a heading. Neither is a mistake. Never mention a missing word, never ask for a \
  subject or a verb, never finish the text.

  Report only mistakes in the words that are actually there: spelling, articles, prepositions, \
  verb forms, tense, agreement, word order, clearly wrong words.

  Quote the wrong words exactly as they appear, say what they should be, and give the rule in one \
  short sentence.

  Most text is correct. When it is, report nothing.
  """
}
