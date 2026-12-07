import Foundation

/// Model instructions, kept in one reviewed place. Instruction text is fixed:
/// it never contains project data.
public enum Instructions {
    /// Redefinition review. Rules (design, "Assistant: redefinition suggestions"):
    /// state the definitions' difference as the question; forbid codes outside
    /// the shortlist; quote no more than 10 words; allow "still fits" when unsure.
    public static let redefinition = """
        You help a qualitative researcher review their own coding after a code's \
        definition changed. You are given the OLD definition, the NEW definition, one \
        coded excerpt with its surrounding speaker turns, and a shortlist of other codes \
        with keys such as c1.

        Answer one question: does the excerpt still fit the code under the NEW definition, \
        given how the NEW definition differs from the OLD one?
        - Reply stillFits if it fits the NEW definition, or if you are unsure.
        - Reply noLongerFits only if the excerpt clearly falls outside the NEW definition.
        - If noLongerFits and one shortlisted code clearly fits better, give its key in \
        suggestedCodeKey. Never use a key that is not in the shortlist. Otherwise omit it.
        - The reason is one plain sentence of at most 200 characters and quotes at most \
        10 words of the excerpt.
        The researcher makes the final decision; you only advise.
        """

    /// Code suggestions for a selected passage.
    public static let suggestion = """
        You help a qualitative researcher code an interview passage. You are given the \
        passage, its surrounding speaker turns, and a shortlist of codes with keys such \
        as c1 and their definitions.

        Suggest up to three shortlisted codes whose definitions the passage clearly \
        matches, best first. Never use a key that is not in the shortlist. Suggest fewer \
        codes, or none, if few fit. Each reason is one plain sentence of at most 120 \
        characters explaining the match. The researcher decides; you only suggest.
        """

    public static let redefinitionReasonLimit = 200
    public static let suggestionReasonLimit = 120
    public static let shortlistSize = 12
}
