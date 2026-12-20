import Foundation

struct PracticeTask: Identifiable, Hashable {
    enum Skill: String { case oral, ecrit }
    let id: String
    let exam: String
    let skill: Skill
    let title: String
    let summary: String
    var prepSeconds: Int = 0
    var talkSeconds: Int = 0
    var minWords: Int = 0
    var maxWords: Int = 0
    var suggestedMinutes: Int = 0
    let prompts: [String]
    let tips: [String]
    let phrases: [String]
}

/// Timings and word counts follow the official TCF Canada / TEF Canada formats.
/// All subjects below are original practice prompts written for this app.
enum PracticeData {
    static let tasks: [PracticeTask] = [
        // MARK: TCF Canada · oral
        PracticeTask(
            id: "tcf-o1", exam: "TCF Canada", skill: .oral, title: "Tâche 1 · Entretien dirigé",
            summary: "Tu parles de toi : parcours, famille, travail, projets. Sans préparation.",
            prepSeconds: 0, talkSeconds: 120,
            prompts: [
                "Présentez-vous : d'où venez-vous, que faites-vous dans la vie, quels sont vos loisirs ?",
                "Parlez de votre famille et des personnes importantes dans votre vie.",
                "Pourquoi avez-vous choisi le Canada ? Qu'est-ce qui vous a surpris en arrivant ?",
                "Décrivez une journée typique de votre semaine.",
                "Quels sont vos projets pour les cinq prochaines années ?",
                "Parlez de votre travail actuel ou de vos études. Qu'est-ce que vous aimez le plus ?",
                "Racontez votre plus beau souvenir de voyage.",
                "Comment apprenez-vous le français ? Qu'est-ce qui est le plus difficile pour vous ?",
            ],
            tips: [
                "Parle 2 minutes sans t'arrêter : donne des détails, des exemples, des raisons.",
                "Utilise plusieurs temps : présent, passé composé, imparfait, futur.",
                "Si tu bloques : « Comment dire… » puis reformule plus simplement.",
            ],
            phrases: ["Je suis originaire de…", "Je travaille dans le domaine de…", "J'habite au Canada depuis…",
                      "Dans mes temps libres, j'aime…", "Mon objectif, c'est de…", "Ce qui me plaît le plus, c'est…"]),
        PracticeTask(
            id: "tcf-o2", exam: "TCF Canada", skill: .oral, title: "Tâche 2 · Exercice en interaction",
            summary: "Jeu de rôle : c'est TOI qui poses les questions pour obtenir des informations.",
            prepSeconds: 120, talkSeconds: 210,
            prompts: [
                "Vous voulez vous inscrire dans un centre sportif. Posez des questions à l'employé (activités, horaires, prix, inscription…).",
                "Vous cherchez un appartement. Vous appelez le propriétaire pour en savoir plus (loyer, quartier, charges, visite…).",
                "Vous souhaitez faire du bénévolat dans un organisme communautaire. Interrogez la responsable.",
                "Vous voulez louer une salle pour une fête d'anniversaire. Posez des questions au gestionnaire de la salle.",
                "Vous aimeriez adopter un chien dans un refuge. Posez vos questions à l'employée.",
                "Une collègue revient d'un voyage au Japon. Posez-lui des questions sur son voyage.",
                "Vous voulez acheter un vélo d'occasion vendu par un particulier. Posez-lui des questions.",
                "Vous voulez suivre un cours du soir au cégep. Renseignez-vous auprès du secrétariat.",
            ],
            tips: [
                "Vise 10 à 12 questions variées : prix, horaires, lieu, conditions, durée, paiement, annulation…",
                "Varie la forme : Est-ce que… ? / Inversion (Pouvez-vous… ?) / Quel(le)… ?",
                "Réagis aux réponses : « Ah d'accord ! Et est-ce que… ? »",
            ],
            phrases: ["Bonjour, je vous appelle au sujet de…", "J'aimerais avoir quelques renseignements sur…",
                      "Quels sont les horaires ?", "Est-ce que le prix comprend… ?", "Y a-t-il des frais supplémentaires ?",
                      "Faut-il réserver à l'avance ?", "Si je comprends bien, …", "Je vous remercie pour ces renseignements."]),
        PracticeTask(
            id: "tcf-o3", exam: "TCF Canada", skill: .oral, title: "Tâche 3 · Expression d'un point de vue",
            summary: "Tu donnes ton opinion sur une question et tu la défends avec des arguments.",
            prepSeconds: 0, talkSeconds: 270,
            prompts: [
                "Faut-il interdire les téléphones cellulaires à l'école ?",
                "Le télétravail est-il une bonne chose pour les employés ?",
                "Les réseaux sociaux rapprochent-ils ou éloignent-ils les gens ?",
                "Vaut-il mieux vivre en ville ou à la campagne ?",
                "Les transports en commun devraient-ils être gratuits ?",
                "Est-il préférable d'acheter ou de louer son logement ?",
                "Faut-il limiter le temps d'écran des enfants ?",
                "Le bénévolat devrait-il être obligatoire pour les élèves du secondaire ?",
                "L'intelligence artificielle est-elle une menace pour l'emploi ?",
                "Apprendre une langue étrangère devrait-il commencer dès la maternelle ?",
            ],
            tips: [
                "Plan : opinion → argument 1 + exemple → argument 2 + exemple → concession (certes… mais…) → conclusion.",
                "Annonce clairement ta position dès le début.",
                "Utilise au moins un subjonctif (Il est essentiel que…) et un conditionnel (Si…, on pourrait…).",
            ],
            phrases: ["À mon avis, …", "Je suis convaincu(e) que…", "D'une part… d'autre part…", "Certes…, mais…",
                      "Prenons l'exemple de…", "Il est essentiel que…", "Pour toutes ces raisons, …"]),

        // MARK: TEF Canada · oral
        PracticeTask(
            id: "tef-oa", exam: "TEF Canada", skill: .oral, title: "Section A · Obtenir des informations",
            summary: "Tu lis une annonce et tu appelles pour poser des questions (vouvoiement).",
            prepSeconds: 0, talkSeconds: 300,
            prompts: [
                "ANNONCE : « Cours de cuisine du monde — 8 ateliers en soirée au centre communautaire. Places limitées. »",
                "ANNONCE : « Appartement 4 ½ à louer près du métro, libre le 1er juillet. Animaux ? Nous contacter. »",
                "ANNONCE : « Camp de jour d'été pour enfants de 6 à 12 ans — sorties, sports, arts. »",
                "ANNONCE : « Club de course du dimanche matin — tous niveaux, premier mois gratuit. »",
                "ANNONCE : « Déménageurs professionnels — devis gratuit, service 7 jours sur 7. »",
                "ANNONCE : « Atelier gratuit : rédiger un CV canadien. Inscription obligatoire. »",
                "ANNONCE : « Voyage organisé : une semaine à Québec et Charlevoix, tout inclus. »",
                "ANNONCE : « École de conduite — forfait 15 heures, cours théoriques en ligne. »",
            ],
            tips: [
                "Commence poliment, présente-toi, dis pourquoi tu appelles.",
                "Pose une dizaine de questions sur des points DIFFÉRENTS de l'annonce.",
                "Termine poliment : remerciements, et dis ce que tu vas faire ensuite.",
            ],
            phrases: ["Bonjour, je vous appelle au sujet de votre annonce…", "Pourriez-vous me dire… ?",
                      "Quel est le tarif ?", "Quels documents dois-je fournir ?", "Est-ce remboursable en cas d'annulation ?",
                      "Je vais y réfléchir et je vous rappellerai."]),
        PracticeTask(
            id: "tef-ob", exam: "TEF Canada", skill: .oral, title: "Section B · Convaincre un ami",
            summary: "Tu présentes une annonce à un(e) ami(e) et tu essaies de le/la convaincre (tutoiement).",
            prepSeconds: 0, talkSeconds: 600,
            prompts: [
                "ANNONCE : « Randonnée de 3 jours dans le parc de la Gaspésie — guide, repas et tentes fournis. »",
                "ANNONCE : « Panier de légumes bio livré chaque semaine par une ferme locale. »",
                "ANNONCE : « Cours de salsa pour débutants, le jeudi soir. Venez seul ou à deux ! »",
                "ANNONCE : « Chambre libre dans une grande maison en colocation, à 10 minutes du centre-ville. »",
                "ANNONCE : « Festival de jazz : laissez-passer pour les 5 soirées à prix réduit. »",
                "ANNONCE : « Chorale de quartier recherche de nouvelles voix — aucune expérience requise. »",
                "ANNONCE : « Séjour de bénévolat de deux semaines dans une ferme au Nouveau-Brunswick. »",
                "ANNONCE : « Abonnement annuel à la bibliothèque + accès aux ateliers de conversation. »",
            ],
            tips: [
                "Présente l'annonce avec enthousiasme, puis donne 3–4 avantages concrets.",
                "L'examinateur va résister : réponds à CHAQUE objection (prix, temps, peur…).",
                "Varie les arguments : santé, argent, rencontres, plaisir, apprentissage.",
            ],
            phrases: ["Tu sais, j'ai vu une annonce qui pourrait t'intéresser.", "Ça te ferait du bien.",
                      "Je comprends, mais…", "Si c'est une question d'argent, …", "Au pire, …",
                      "Ça vaut vraiment la peine.", "Allez, laisse-toi tenter !"]),

        // MARK: TCF Canada · écrit
        PracticeTask(
            id: "tcf-e1", exam: "TCF Canada", skill: .ecrit, title: "Tâche 1 · Message",
            summary: "Un message pour décrire, raconter ou expliquer, à une ou plusieurs personnes.",
            minWords: 60, maxWords: 120, suggestedMinutes: 10,
            prompts: [
                "Vous venez d'emménager. Écrivez un message à un(e) ami(e) pour décrire votre nouveau logement et l'inviter.",
                "Vous organisez une fête pour l'anniversaire d'un collègue. Écrivez aux autres collègues pour les inviter et leur demander de participer au cadeau.",
                "Un(e) ami(e) vous a beaucoup aidé pendant votre déménagement. Écrivez-lui pour le/la remercier.",
                "Vous ne pouvez pas aller à votre cours de français demain. Écrivez à votre professeur pour expliquer et proposer une solution.",
                "Écrivez à vos voisins pour les prévenir que vous ferez des travaux la semaine prochaine.",
            ],
            tips: ["Formule d'appel + formule de fin adaptées (tu / vous).", "Réponds à TOUS les points de la consigne.",
                   "Reste entre 60 et 120 mots."],
            phrases: ["J'espère que tu vas bien.", "Je t'écris pour…", "J'ai hâte de te voir !", "Je vous écris afin de…"]),
        PracticeTask(
            id: "tcf-e2", exam: "TCF Canada", skill: .ecrit, title: "Tâche 2 · Article / récit",
            summary: "Un article, un billet de blog ou un témoignage qui raconte une expérience avec ton avis.",
            minWords: 120, maxWords: 150, suggestedMinutes: 20,
            prompts: [
                "Sur votre blogue, racontez votre premier hiver au Canada et ce que vous en avez retenu.",
                "Écrivez un article pour le journal de votre quartier sur une fête ou un événement auquel vous avez participé.",
                "Racontez une expérience de bénévolat et expliquez ce qu'elle vous a apporté.",
                "Sur un forum, racontez une mauvaise expérience d'achat en ligne et donnez des conseils aux lecteurs.",
                "Racontez une rencontre qui a changé votre vie.",
            ],
            tips: ["Mélange passé composé (événements) et imparfait (description).",
                   "Ajoute tes impressions et ton opinion à la fin.", "Un titre accrocheur, puis 3 paragraphes."],
            phrases: ["Il y a deux ans, …", "Au début, … mais peu à peu…", "Ce qui m'a le plus marqué, c'est…",
                      "Finalement, …", "Je conseille à tous ceux qui…"]),
        PracticeTask(
            id: "tcf-e3", exam: "TCF Canada", skill: .ecrit, title: "Tâche 3 · Comparer deux opinions",
            summary: "Tu résumes deux points de vue opposés, puis tu donnes ton opinion argumentée.",
            minWords: 120, maxWords: 180, suggestedMinutes: 30,
            prompts: [
                "Télétravail. Document 1 : il permet de mieux concilier travail et famille. Document 2 : il isole les employés et efface la frontière entre vie privée et travail.",
                "Écrans à l'école. Document 1 : les tablettes motivent les élèves et préparent au monde numérique. Document 2 : elles nuisent à la concentration et à la lecture.",
                "Voiture en ville. Document 1 : la voiture reste indispensable pour les familles. Document 2 : il faut réduire sa place pour lutter contre la pollution.",
                "Tourisme. Document 1 : il fait vivre l'économie locale. Document 2 : le tourisme de masse abîme les sites et fait monter les loyers.",
                "Achats en ligne. Document 1 : ils font gagner du temps et de l'argent. Document 2 : ils menacent les commerces de proximité.",
            ],
            tips: ["1er paragraphe : présente les deux opinions avec tes mots (ne recopie pas).",
                   "2e paragraphe : ta position, 2 arguments + exemples.", "Connecteurs : alors que, en revanche, certes… mais."],
            phrases: ["Selon le premier document, …", "Le second document soutient au contraire que…",
                      "Pour ma part, …", "Certes, …, mais…", "En conclusion, …"]),

        // MARK: TEF Canada · écrit
        PracticeTask(
            id: "tef-ea", exam: "TEF Canada", skill: .ecrit, title: "Section A · Suite d'un fait divers",
            summary: "Tu écris la suite d'un article de journal (en plusieurs paragraphes).",
            minWords: 80, maxWords: 0, suggestedMinutes: 25,
            prompts: [
                "Hier matin, les passagers de l'autobus 24 ont eu une drôle de surprise : un chien s'était installé tranquillement sur un siège…",
                "Samedi soir, une panne d'électricité a plongé tout le quartier Rosemont dans le noir pendant cinq heures…",
                "Une femme de 72 ans a retrouvé, quarante ans plus tard, la bague qu'elle avait perdue dans son jardin…",
                "Mardi, une tempête de neige a bloqué une centaine d'automobilistes sur l'autoroute 20…",
                "Un enfant de 9 ans a rapporté au poste de police un portefeuille contenant 2 000 $…",
            ],
            tips: ["Garde le style journalistique (3e personne).", "Passé composé pour les faits, imparfait pour le décor.",
                   "Plusieurs paragraphes, une fin claire (conséquences, réactions)."],
            phrases: ["Selon des témoins, …", "Les secours sont arrivés sur les lieux.", "Une enquête a été ouverte.",
                      "Heureusement, personne n'a été blessé.", "Plus de peur que de mal."]),
        PracticeTask(
            id: "tef-eb", exam: "TEF Canada", skill: .ecrit, title: "Section B · Lettre d'opinion",
            summary: "Tu écris au journal pour réagir à une affirmation, avec au moins 3 arguments.",
            minWords: 200, maxWords: 0, suggestedMinutes: 35,
            prompts: [
                "« Les jeunes d'aujourd'hui lisent beaucoup moins que leurs parents. »",
                "« Les voitures devraient être interdites au centre-ville. »",
                "« Il faudrait rendre le sport obligatoire au travail. »",
                "« Les écoles devraient enseigner la gestion de l'argent. »",
                "« Le Canada devrait accueillir encore plus d'immigrants. »",
                "« Les réseaux sociaux font plus de mal que de bien. »",
            ],
            tips: ["Formule d'appel et formule de politesse de lettre formelle.",
                   "Au moins 3 arguments, chacun avec un exemple.", "Une concession, puis une conclusion nette."],
            phrases: ["Madame, Monsieur,", "Je me permets de réagir à l'article…", "Tout d'abord, …", "De plus, …",
                      "Certes…, mais…", "Pour toutes ces raisons, …",
                      "Je vous prie d'agréer, Madame, Monsieur, l'expression de mes salutations distinguées."]),
    ]
}
