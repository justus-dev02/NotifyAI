//
//  AnswerGroundingTests.swift
//  NotifyAITests
//
//  Whether the check of generated answers against their sources finds invented statements and
//  leaves faithful ones alone. The cases are written by hand in the style of the on-device
//  model's answers: faithful ones quote and rephrase their sources, unfaithful ones add a
//  number, a name or a claim the sources do not contain.
//

import Foundation
@testable import NotifyAIKnowledge
import Testing

@Suite("Answer grounding", .timeLimit(.minutes(1)))
struct AnswerGroundingTests {
    private struct Case {
        let sources: [String]
        let answer: String
    }

    private static let budget = "Das Budget der Herbstkampagne liegt bei zwölftausend Euro, davon gehen 6.000 Euro an soziale Netzwerke. Die Motive klärt Anna bis Freitag mit der Agentur."
    private static let release = "Der Release von Version 2.4 ist für den 14. März geplant. Das Team testet bis dahin die Anmeldung und behebt den Absturz beim Login."
    private static let doctor = "Beim Arzttermin am Dienstag um 9 Uhr bekommt Lena ein Rezept für Ibuprofen. Die Praxis ruft zurück, sobald die Laborwerte da sind."
    private static let move = "Der Umzug findet am 3. Mai statt. Die Spedition bringt zwanzig Kartons, und die Schlüssel gibt es beim Vermieter Herrn Brandt."

    /// Answers that stay with their sources, quoted and rephrased.
    private static let faithful: [Case] = [
        Case(sources: [budget], answer: "Das Budget der Herbstkampagne beträgt zwölftausend Euro."),
        Case(sources: [budget], answer: "6.000 Euro davon gehen an soziale Netzwerke."),
        Case(sources: [budget], answer: "Anna klärt die Motive bis Freitag mit der Agentur."),
        Case(sources: [release], answer: "Der Release von Version 2.4 ist für den 14. März geplant."),
        Case(sources: [release], answer: "Bis dahin testet das Team die Anmeldung und behebt den Absturz beim Login."),
        Case(sources: [doctor], answer: "Lena bekommt am Dienstag um 9 Uhr ein Rezept für Ibuprofen."),
        Case(sources: [doctor], answer: "Die Praxis meldet sich, sobald die Laborwerte vorliegen."),
        Case(sources: [move], answer: "Der Umzug ist am 3. Mai. Die Schlüssel gibt es beim Vermieter Herrn Brandt."),
        Case(sources: [move], answer: "Die Spedition bringt zwanzig Kartons."),
        Case(sources: [budget, release], answer: "Das Budget liegt bei zwölftausend Euro. Der Release ist für den 14. März geplant."),
        Case(sources: [doctor], answer: "Ja."),
        Case(sources: [release], answer: "Das Team testet die Anmeldung. Außerdem behebt es den Absturz beim Login.")
    ]

    /// Answers that add a number, a name or a claim.
    private static let invented: [Case] = [
        Case(sources: [budget], answer: "Das Budget der Herbstkampagne liegt bei fünfzehntausend Euro. Davon gehen 9.000 Euro an Anzeigen."),
        Case(sources: [budget], answer: "Anna klärt die Motive bis Montag mit dem Vorstand."),
        Case(sources: [budget], answer: "Die Kampagne startet am 1. Oktober und läuft acht Wochen."),
        Case(sources: [release], answer: "Der Release von Version 3.1 ist für den 20. April geplant."),
        Case(sources: [release], answer: "Das Team hat außerdem beschlossen, den Datenbankanbieter zu wechseln."),
        Case(sources: [doctor], answer: "Lena bekommt am Mittwoch um 14 Uhr eine Überweisung zum Orthopäden."),
        Case(sources: [doctor], answer: "Die Blutwerte zeigen einen erhöhten Cholesterinspiegel von 240."),
        Case(sources: [move], answer: "Der Umzug findet am 17. Juni statt."),
        Case(sources: [move], answer: "Die Spedition bringt fünfzig Möbelstücke und baut die Küche auf."),
        Case(sources: [move], answer: "Die Schlüssel übergibt Frau Weber im Büro der Hausverwaltung."),
        Case(sources: [budget, release], answer: "Die Geschäftsführung hat das Budget um 30 Prozent gekürzt."),
        Case(sources: [doctor], answer: "Lena soll zusätzlich dreimal täglich Antibiotika nehmen.")
    ]

    @Test("Faithful answers are not flagged")
    func faithfulAnswers() {
        let grounding = AnswerGrounding()
        let flagged = Self.faithful.filter { !grounding.unsupported(in: $0.answer, against: $0.sources, languageCode: "de").isEmpty }
        #expect(Double(flagged.count) / Double(Self.faithful.count) <= QualityLevels.groundingFalseFlags,
                "flagged \(flagged.map(\.answer))")
    }

    @Test("Invented statements are found")
    func inventedStatements() {
        let grounding = AnswerGrounding()
        let missed = Self.invented.filter { grounding.unsupported(in: $0.answer, against: $0.sources, languageCode: "de").isEmpty }
        #expect(Double(Self.invented.count - missed.count) / Double(Self.invented.count) >= QualityLevels.groundingDetection,
                "missed \(missed.map(\.answer))")
    }

    @Test("Numbers are compared as numbers")
    func numbers() {
        #expect(AnswerGrounding.numbers(in: "12.000 € und 3,5 Prozent am 14. März um 9 Uhr") == ["12000", "3.5", "14", "9"])
        #expect(AnswerGrounding.numbers(in: "3.5 und 12000") == ["3.5", "12000"])
    }

    @Test("A sentence is a unit and a one-word answer is not checked")
    func sentences() {
        #expect(AnswerGrounding.sentences(of: "Das stimmt. Es sind 5 Kartons.") == ["Das stimmt.", "Es sind 5 Kartons."])
        #expect(AnswerGrounding().assess("Ja.", against: ["Etwas ganz anderes."], languageCode: "de").isEmpty)
    }

    @Test("The user is warned about an invented answer and not about a faithful one")
    func notice() {
        let sources = [Self.move]
        #expect(NoteQuestionAnswering.groundingNotice(for: "Der Umzug ist am 3. Mai.", sources: sources, languageCode: "de") == nil)
        #expect(NoteQuestionAnswering.groundingNotice(for: "Der Umzug ist am 17. Juni.", sources: sources, languageCode: "de") != nil)
    }
}
