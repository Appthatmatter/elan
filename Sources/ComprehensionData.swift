import Foundation

/// Original practice documents in the style of the TCF/TEF listening and reading sections.
struct CompQuestion: Hashable {
    let prompt: String
    let options: [String]
    let answer: Int
    let why: String
}

struct CompItem: Identifiable, Hashable {
    enum Kind { case listen, read }
    let id: String
    let kind: Kind
    let level: String
    let title: String
    let context: String
    let text: String
    let questions: [CompQuestion]
}

enum ComprehensionData {
    static let items: [CompItem] = listening + reading

    // MARK: Listening (read aloud by the iPhone's French voice)
    static let listening: [CompItem] = [
        CompItem(id: "co1", kind: .listen, level: "B1", title: "Message sur le répondeur",
                 context: "Vous écoutez un message téléphonique.",
                 text: "Bonjour, ici Nadia Roy, de la clinique dentaire du Plateau. Je vous appelle pour votre rendez-vous de jeudi à 14 heures. Malheureusement, la docteure sera absente ce jour-là. Nous pouvons vous proposer vendredi à 9 heures 30 ou lundi à 16 heures. Merci de nous rappeler avant mercredi midi au 514 555-0142. Bonne journée !",
                 questions: [
                    CompQuestion(prompt: "Pourquoi la clinique appelle-t-elle ?", options: ["Pour confirmer le rendez-vous", "Pour déplacer le rendez-vous", "Pour annoncer un nouveau tarif", "Pour demander un paiement"], answer: 1, why: "La docteure sera absente jeudi : on propose deux autres dates."),
                    CompQuestion(prompt: "Avant quand faut-il rappeler ?", options: ["Jeudi à 14 h", "Vendredi à 9 h 30", "Mercredi midi", "Lundi à 16 h"], answer: 2, why: "« Merci de nous rappeler avant mercredi midi »."),
                 ]),
        CompItem(id: "co2", kind: .listen, level: "B1", title: "Annonce dans le métro",
                 context: "Vous êtes dans une station de métro.",
                 text: "Votre attention, s'il vous plaît. En raison de travaux, la station Berri-UQAM sera fermée ce week-end, de samedi 6 heures à dimanche 22 heures. Des autobus de remplacement circuleront toutes les cinq minutes entre les stations Sherbrooke et Champ-de-Mars. Nous nous excusons des inconvénients.",
                 questions: [
                    CompQuestion(prompt: "Que se passera-t-il ce week-end ?", options: ["Le métro sera gratuit", "Une station sera fermée", "Les trains seront plus fréquents", "Une nouvelle ligne ouvrira"], answer: 1, why: "La station Berri-UQAM sera fermée à cause de travaux."),
                    CompQuestion(prompt: "Quelle solution est proposée ?", options: ["Des taxis gratuits", "Des vélos en libre-service", "Des autobus de remplacement", "Un remboursement"], answer: 2, why: "« Des autobus de remplacement circuleront toutes les cinq minutes »."),
                 ]),
        CompItem(id: "co3", kind: .listen, level: "B1", title: "Conversation entre collègues",
                 context: "Deux collègues parlent au bureau.",
                 text: "— Tu viens au souper d'équipe vendredi ? — J'aimerais bien, mais ma fille a un spectacle à l'école ce soir-là. — Ah, dommage ! On pourrait le déplacer à jeudi, si ça t'arrange. — Jeudi, ce serait parfait. Je vais en parler à Julie.",
                 questions: [
                    CompQuestion(prompt: "Pourquoi la personne ne peut-elle pas venir vendredi ?", options: ["Elle travaille tard", "Elle est malade", "Elle va au spectacle de sa fille", "Elle part en voyage"], answer: 2, why: "« Ma fille a un spectacle à l'école ce soir-là »."),
                    CompQuestion(prompt: "Que propose le collègue ?", options: ["D'annuler le souper", "De changer de jour", "De changer de restaurant", "D'inviter Julie"], answer: 1, why: "Il propose de déplacer le souper à jeudi."),
                 ]),
        CompItem(id: "co4", kind: .listen, level: "B2", title: "Bulletin météo",
                 context: "Vous écoutez la radio le matin.",
                 text: "Une tempête hivernale touchera le sud du Québec dès cet après-midi. On attend entre 20 et 30 centimètres de neige, accompagnés de forts vents qui causeront de la poudrerie. Les automobilistes sont invités à éviter les déplacements non essentiels jusqu'à demain matin. Plusieurs centres de services scolaires ont déjà annoncé la fermeture des écoles.",
                 questions: [
                    CompQuestion(prompt: "Que conseille-t-on aux automobilistes ?", options: ["De rouler plus vite", "De limiter leurs déplacements", "De prendre l'autoroute", "D'acheter des pneus d'hiver"], answer: 1, why: "« Éviter les déplacements non essentiels »."),
                    CompQuestion(prompt: "Qu'apprend-on sur les écoles ?", options: ["Elles ouvriront plus tard", "Certaines seront fermées", "Les cours seront en ligne", "Rien n'est décidé"], answer: 1, why: "« Plusieurs centres de services scolaires ont déjà annoncé la fermeture des écoles »."),
                 ]),
        CompItem(id: "co5", kind: .listen, level: "B2", title: "Reportage : le télétravail",
                 context: "Vous écoutez un court reportage.",
                 text: "Depuis la pandémie, près d'un employé sur trois travaille au moins un jour par semaine à la maison. Si la plupart apprécient le temps gagné sur les trajets, plusieurs disent souffrir d'isolement. Les experts recommandent donc un modèle hybride, avec deux ou trois jours au bureau, pour préserver les liens entre collègues.",
                 questions: [
                    CompQuestion(prompt: "Quel inconvénient du télétravail est mentionné ?", options: ["Le coût de l'équipement", "L'isolement", "Les longs trajets", "La baisse des salaires"], answer: 1, why: "« Plusieurs disent souffrir d'isolement »."),
                    CompQuestion(prompt: "Que recommandent les experts ?", options: ["Le retour au bureau à temps plein", "Le télétravail à 100 %", "Un modèle hybride", "Des horaires plus courts"], answer: 2, why: "Un modèle hybride avec deux ou trois jours au bureau."),
                 ]),
        CompItem(id: "co6", kind: .listen, level: "B1", title: "À la pharmacie",
                 context: "Une cliente parle au pharmacien.",
                 text: "— Bonjour, j'ai une ordonnance à faire remplir. — Bien sûr. Vous avez votre carte d'assurance maladie ? — Oui, la voici. Est-ce que ce sera prêt aujourd'hui ? — Il faut compter environ une heure. Vous pouvez faire vos courses et revenir vers quinze heures.",
                 questions: [
                    CompQuestion(prompt: "Que demande le pharmacien ?", options: ["Une pièce d'identité avec photo", "La carte d'assurance maladie", "Le paiement à l'avance", "Le numéro du médecin"], answer: 1, why: "« Vous avez votre carte d'assurance maladie ? »"),
                    CompQuestion(prompt: "Quand le médicament sera-t-il prêt ?", options: ["Tout de suite", "Dans environ une heure", "Demain matin", "Dans une semaine"], answer: 1, why: "« Il faut compter environ une heure »."),
                 ]),
        CompItem(id: "co7", kind: .listen, level: "B2", title: "Entrevue avec une bénévole",
                 context: "Une bénévole parle de son expérience.",
                 text: "Quand je suis arrivée à Sherbrooke, je ne connaissais personne. Une voisine m'a parlé de la banque alimentaire du quartier. J'y fais du bénévolat deux soirs par semaine depuis un an. Au début, c'était surtout pour pratiquer mon français, mais aujourd'hui, ce sont mes amis là-bas qui me font revenir.",
                 questions: [
                    CompQuestion(prompt: "Pourquoi a-t-elle commencé le bénévolat ?", options: ["Pour trouver un emploi", "Pour pratiquer son français", "Parce que c'était obligatoire", "Pour aider sa voisine"], answer: 1, why: "« Au début, c'était surtout pour pratiquer mon français »."),
                    CompQuestion(prompt: "Qu'est-ce qui la motive aujourd'hui ?", options: ["L'argent", "Ses amis là-bas", "Son patron", "Les cours de cuisine"], answer: 1, why: "« Ce sont mes amis là-bas qui me font revenir »."),
                 ]),
        CompItem(id: "co8", kind: .listen, level: "B2", title: "Message de l'école",
                 context: "Vous recevez un message vocal de l'école de votre enfant.",
                 text: "Bonjour, c'est Martin Gagnon, l'enseignant de Léa. Je tenais à vous dire que Léa fait de beaux progrès en lecture. Par contre, elle oublie souvent ses devoirs de mathématiques. Pourriez-vous vérifier son agenda chaque soir ? Je reste disponible pour une rencontre si vous le souhaitez.",
                 questions: [
                    CompQuestion(prompt: "Quel est le problème mentionné ?", options: ["Léa lit mal", "Léa oublie ses devoirs de maths", "Léa est souvent en retard", "Léa se dispute avec ses amis"], answer: 1, why: "« Elle oublie souvent ses devoirs de mathématiques »."),
                    CompQuestion(prompt: "Que demande l'enseignant aux parents ?", options: ["De l'appeler demain", "De vérifier l'agenda chaque soir", "D'acheter des livres", "De venir à l'école lundi"], answer: 1, why: "« Pourriez-vous vérifier son agenda chaque soir ? »"),
                 ]),
        CompItem(id: "co9", kind: .listen, level: "B2", title: "Chronique : le gaspillage alimentaire",
                 context: "Vous écoutez une chronique à la radio.",
                 text: "Chaque année, une famille canadienne jette des centaines de dollars de nourriture. Pourtant, quelques gestes simples suffisent : planifier ses repas, vérifier son frigo avant de faire l'épicerie et congeler les restes. Certaines épiceries vendent même à rabais les fruits et légumes moins beaux, mais parfaitement bons.",
                 questions: [
                    CompQuestion(prompt: "Quel est le thème principal ?", options: ["Le prix de l'épicerie", "Le gaspillage alimentaire", "Les produits bio", "La cuisine rapide"], answer: 1, why: "Toute la chronique parle de nourriture jetée et de solutions."),
                    CompQuestion(prompt: "Selon la chronique, que font certaines épiceries ?", options: ["Elles livrent gratuitement", "Elles vendent moins cher les légumes moins beaux", "Elles ferment le dimanche", "Elles interdisent les sacs"], answer: 1, why: "« Vendent à rabais les fruits et légumes moins beaux »."),
                 ]),
        CompItem(id: "co10", kind: .listen, level: "B1", title: "Inscription à un cours",
                 context: "Un homme appelle un centre communautaire.",
                 text: "— Bonjour, je voudrais m'inscrire au cours de conversation française. — Avec plaisir. Le cours a lieu le mardi soir, de 18 h 30 à 20 h, pendant dix semaines. — Et combien ça coûte ? — C'est gratuit pour les résidents du quartier, mais il faut apporter une preuve d'adresse.",
                 questions: [
                    CompQuestion(prompt: "Combien coûte le cours pour les résidents ?", options: ["10 $", "Il est gratuit", "20 $ par semaine", "Le prix n'est pas mentionné"], answer: 1, why: "« C'est gratuit pour les résidents du quartier »."),
                    CompQuestion(prompt: "Que faut-il apporter ?", options: ["Une photo", "Une preuve d'adresse", "Un diplôme", "Un manuel"], answer: 1, why: "« Il faut apporter une preuve d'adresse »."),
                 ]),
    ]

    // MARK: Reading
    static let reading: [CompItem] = [
        CompItem(id: "ce1", kind: .read, level: "B1", title: "Avis aux locataires",
                 context: "Document affiché dans un immeuble.",
                 text: "AVIS AUX LOCATAIRES\nDes travaux de peinture auront lieu dans les corridors du 12 au 16 mai, de 8 h à 17 h. Pendant cette période, l'ascenseur ne sera accessible qu'aux personnes à mobilité réduite. Nous vous prions de ne laisser aucun objet (bottes, vélos, poussettes) dans les corridors. Merci de votre collaboration.\nLa gestion",
                 questions: [
                    CompQuestion(prompt: "Qui pourra utiliser l'ascenseur pendant les travaux ?", options: ["Tous les locataires", "Les personnes à mobilité réduite", "Les ouvriers seulement", "Personne"], answer: 1, why: "« Accessible qu'aux personnes à mobilité réduite » (ne… que = seulement)."),
                    CompQuestion(prompt: "Que demande la gestion ?", options: ["De payer le loyer plus tôt", "De ne rien laisser dans les corridors", "De peindre son appartement", "De quitter l'immeuble"], answer: 1, why: "« Ne laisser aucun objet dans les corridors »."),
                 ]),
        CompItem(id: "ce2", kind: .read, level: "B2", title: "Article : la semaine de quatre jours",
                 context: "Extrait d'un article de journal.",
                 text: "Plusieurs entreprises québécoises testent la semaine de quatre jours, sans baisse de salaire. Selon les premiers résultats, les employés se disent moins stressés et l'absentéisme a diminué. Toutefois, ce modèle reste difficile à appliquer dans les secteurs où une présence continue est nécessaire, comme la santé ou le commerce de détail. Les syndicats, eux, réclament que l'expérience soit élargie au secteur public.",
                 questions: [
                    CompQuestion(prompt: "Quel résultat positif est mentionné ?", options: ["Les salaires ont augmenté", "L'absentéisme a diminué", "Les ventes ont doublé", "Les heures ont augmenté"], answer: 1, why: "« L'absentéisme a diminué »."),
                    CompQuestion(prompt: "Quelle limite du modèle est évoquée ?", options: ["Il coûte trop cher", "Il est difficile dans certains secteurs", "Les employés le refusent", "Il est interdit par la loi"], answer: 1, why: "« Difficile à appliquer dans les secteurs où une présence continue est nécessaire »."),
                    CompQuestion(prompt: "Que demandent les syndicats ?", options: ["L'arrêt de l'expérience", "Son extension au secteur public", "Une baisse des salaires", "Des journées plus longues"], answer: 1, why: "« Réclament que l'expérience soit élargie au secteur public »."),
                 ]),
        CompItem(id: "ce3", kind: .read, level: "B1", title: "Courriel d'un propriétaire",
                 context: "Vous recevez ce courriel.",
                 text: "Bonjour M. Diallo,\nJe vous confirme que votre bail sera renouvelé le 1er juillet aux mêmes conditions, à l'exception du loyer, qui passera de 1 350 $ à 1 395 $ par mois. Si vous refusez cette augmentation, vous devez me répondre par écrit dans un délai d'un mois.\nCordialement,\nSophie Lavoie",
                 questions: [
                    CompQuestion(prompt: "Qu'est-ce qui change dans le nouveau bail ?", options: ["La durée", "Le loyer", "L'adresse", "Rien"], answer: 1, why: "Seul le loyer change : 1 350 $ → 1 395 $."),
                    CompQuestion(prompt: "Que doit faire le locataire s'il refuse ?", options: ["Déménager immédiatement", "Répondre par écrit dans un mois", "Appeler la police", "Payer une amende"], answer: 1, why: "« Vous devez me répondre par écrit dans un délai d'un mois »."),
                 ]),
        CompItem(id: "ce4", kind: .read, level: "B2", title: "Opinion : faut-il interdire les cellulaires à l'école ?",
                 context: "Lettre d'un lecteur dans un journal.",
                 text: "On présente souvent l'interdiction des cellulaires en classe comme une solution miracle. Certes, les écrans dérangent la concentration. Mais interdire ne suffit pas : il faut surtout apprendre aux jeunes à utiliser ces outils de façon responsable. Sinon, on ne fait que repousser le problème à la sortie de l'école.",
                 questions: [
                    CompQuestion(prompt: "Quelle est la position de l'auteur ?", options: ["Il est totalement pour l'interdiction", "L'interdiction ne suffit pas, il faut éduquer", "Les cellulaires sont sans danger", "Il faut interdire Internet"], answer: 1, why: "« Interdire ne suffit pas : il faut surtout apprendre aux jeunes… »."),
                    CompQuestion(prompt: "Quel connecteur introduit la concession ?", options: ["Sinon", "Certes", "Surtout", "Souvent"], answer: 1, why: "« Certes… Mais… » = concession puis argument."),
                 ]),
        CompItem(id: "ce5", kind: .read, level: "B2", title: "Offre d'emploi",
                 context: "Annonce publiée en ligne.",
                 text: "Coordonnateur(-trice) de projets – Organisme communautaire\nPoste permanent, 35 h/semaine. Tâches : planifier les activités, gérer une équipe de bénévoles, rédiger des rapports. Exigences : diplôme collégial ou universitaire, 2 ans d'expérience, excellent français écrit. Le bilinguisme est un atout. Télétravail possible un jour par semaine. Faites parvenir votre candidature avant le 15 mars.",
                 questions: [
                    CompQuestion(prompt: "Quelle condition est obligatoire ?", options: ["Le bilinguisme", "Un excellent français écrit", "Une voiture", "5 ans d'expérience"], answer: 1, why: "« Excellent français écrit » est dans les exigences ; le bilinguisme est seulement un atout."),
                    CompQuestion(prompt: "Que signifie « un atout » ici ?", options: ["Une obligation", "Un avantage", "Un défaut", "Un salaire"], answer: 1, why: "Un atout = un avantage, un plus (pas obligatoire)."),
                 ]),
        CompItem(id: "ce6", kind: .read, level: "B2", title: "Article : la crise du logement",
                 context: "Extrait d'un article.",
                 text: "Le taux d'inoccupation des logements locatifs reste très bas dans la plupart des grandes villes. Résultat : les loyers grimpent et de nombreux ménages consacrent plus de 30 % de leurs revenus au logement. Pour répondre à la crise, la ville prévoit de construire des logements sociaux et d'encadrer les locations de courte durée, accusées de retirer des appartements du marché.",
                 questions: [
                    CompQuestion(prompt: "Quelle est la conséquence du faible taux d'inoccupation ?", options: ["Les loyers baissent", "Les loyers augmentent", "Les villes se vident", "Les ménages déménagent à l'étranger"], answer: 1, why: "« Résultat : les loyers grimpent »."),
                    CompQuestion(prompt: "Pourquoi la ville veut-elle encadrer les locations de courte durée ?", options: ["Elles sont trop chères", "Elles retirent des appartements du marché", "Elles sont bruyantes", "Elles paient trop d'impôts"], answer: 1, why: "« Accusées de retirer des appartements du marché »."),
                 ]),
    ]
}
