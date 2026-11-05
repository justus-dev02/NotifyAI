//
//  Seeds.swift
//  synthetic-corpus
//
//  What the corpus is about. Every domain becomes two unrelated projects with two or three
//  notes each: notes of one project belong together, notes of the other project in the same
//  domain do not, although they share the vocabulary. That is what makes related notes and
//  search hard, as in a real library.
//
//  None of the domains, and none of the topics of unanswerable questions, is a topic of
//  NotifyAITests/SearchEvaluationCorpus.json: that corpus measures how well the learned
//  models generalize, so nothing of it may be learned.
//

struct Domain {
    let language: String
    let description: String
}

enum Seeds {
    static let domains: [Domain] = [
        Domain(language: "de", description: "Vorstandssitzung eines Sportvereins (Mitgliedsbeiträge, Turniere, Hallenzeiten)"),
        Domain(language: "de", description: "Renovierung eines Badezimmers mit einem Handwerksbetrieb"),
        Domain(language: "de", description: "Produktentwicklung eines Haushaltsgeräts in einem Hardware-Team"),
        Domain(language: "de", description: "Gespräch mit einem Lieferanten über Verpackungen und Preise"),
        Domain(language: "de", description: "Projektmeeting zur neuen Website eines Restaurants"),
        Domain(language: "de", description: "Sitzung im Gemeinderat zu einem Bauvorhaben im Ort"),
        Domain(language: "de", description: "Probe und Konzertplanung einer Band"),
        Domain(language: "de", description: "Eigentümerversammlung einer Wohnanlage mit der Hausverwaltung"),
        Domain(language: "de", description: "Einarbeitung einer neuen Mitarbeiterin in einem Labor"),
        Domain(language: "de", description: "Vorlesung Geschichte an der Universität"),
        Domain(language: "de", description: "Vorlesung Chemie an der Universität"),
        Domain(language: "de", description: "Elterngespräch in der Kita"),
        Domain(language: "de", description: "Termin beim Tierarzt mit einem Haustier"),
        Domain(language: "de", description: "Fahrstunde und Vorbereitung auf die Führerscheinprüfung"),
        Domain(language: "de", description: "Planung einer Rundreise mit Freunden"),
        Domain(language: "de", description: "Vertriebsmeeting eines Anbieters von Solaranlagen"),
        Domain(language: "de", description: "Schulung des Kundenservice an der Hotline"),
        Domain(language: "de", description: "IT-Projekt zur Umstellung der E-Mail- und Kalendersysteme"),
        Domain(language: "de", description: "Treffen einer Forschungsgruppe in der Biologie"),
        Domain(language: "de", description: "Planung einer neuen Podcast-Staffel"),
        Domain(language: "de", description: "Treffen eines Buchclubs"),
        Domain(language: "de", description: "Baubesprechung zum Neubau einer Lagerhalle"),
        Domain(language: "de", description: "Beratung bei der Bank zur Finanzierung eines Hauses"),
        Domain(language: "de", description: "Ernährungsberatung"),
        Domain(language: "de", description: "Gespräch eines Startups mit Investoren"),
        Domain(language: "de", description: "Mitarbeitergespräch über Jahresziele und Weiterbildung"),
        Domain(language: "de", description: "Kurs für Erste Hilfe"),
        Domain(language: "de", description: "Weingut während der Lese"),
        Domain(language: "en", description: "Launch planning of a mobile fitness app"),
        Domain(language: "en", description: "Organizing an industry conference"),
        Domain(language: "en", description: "Onboarding a new client at an accounting firm"),
        Domain(language: "en", description: "University seminar on climate policy"),
        Domain(language: "en", description: "Hiring a data analyst"),
        Domain(language: "en", description: "Production schedule of a short film"),
        Domain(language: "fr", description: "Réunion d'une association de quartier"),
        Domain(language: "fr", description: "Rénovation d'une boulangerie"),
        Domain(language: "es", description: "Organización de un festival de música"),
        Domain(language: "es", description: "Reunión del equipo de ventas de una bodega"),
        Domain(language: "it", description: "Riunione di condominio"),
        Domain(language: "it", description: "Lezione di un corso di cucina"),
    ]

    /// Topics no note is about. Questions about them are answered by no note.
    static let absentTopics: [(language: String, topic: String)] = [
        ("de", "die Pflege eines Aquariums"), ("de", "ein Schachturnier"), ("de", "Kryptowährungen"),
        ("de", "der Bau eines Gartenteichs"), ("de", "ein Yoga-Wochenende"), ("de", "die Reparatur eines Fahrrads"),
        ("de", "ein Marathon-Training"), ("de", "die Steuererklärung für eine Ferienwohnung"), ("de", "ein Opernbesuch"),
        ("de", "die Zucht von Tomaten auf dem Balkon"), ("de", "ein Videospiel-Turnier"), ("de", "das Stricken eines Pullovers"),
        ("de", "die Wartung einer Heizung"), ("de", "ein Kreuzworträtsel"), ("de", "die Adoption eines Pferdes"),
        ("de", "ein Segelkurs am See"), ("de", "die Geschichte des alten Ägypten"), ("de", "ein Escape Room"),
        ("de", "die Pflege von Orchideen"), ("de", "eine Mondfinsternis"), ("de", "das Brauen von eigenem Bier"),
        ("de", "ein Tanzkurs für Salsa"), ("de", "die Wahl eines neuen Smartphones"), ("de", "ein Flohmarkt im Park"),
        ("en", "a hiking trip in the Alps"), ("en", "learning to play the piano"), ("en", "a chess club"),
        ("en", "building a treehouse"), ("en", "a pottery class"), ("en", "restoring a vintage motorcycle"),
    ]

    static func languageName(_ code: String) -> String {
        switch code {
        case "de": "German"
        case "en": "English"
        case "fr": "French"
        case "es": "Spanish"
        case "it": "Italian"
        default: code
        }
    }

    /// The language crosslingual questions about a note are asked in.
    static func otherLanguage(for code: String) -> String {
        code == "de" ? "en" : "de"
    }
}
