# Historique des versions

## 3.4.2 — 07/12/2026
- Plantages : quand le PC avait eu un écran bleu, les autres arrêts brutaux n'étaient plus signalés (et pouvaient être annoncés « Résolu » à tort). Ils sont désormais comptés à part, au-delà des écrans bleus. À partir de 10 en 30 jours, le conseil est plus appuyé.
- Les extinctions par appui long sur le bouton sont distinguées des arrêts brutaux et signalées sans alarmer.
- Logiciels à mettre à jour : quand winget ne connaît pas la version installée, seule la nouvelle version est affichée (plus de « < 175.2… → … ») ; la version n'est plus répétée dans le nom du logiciel.
- Site : l'empreinte indiquée dans la question « Vérifier le fichier téléchargé » était restée celle de la version 3.3.

## 3.4.1 — 07/12/2026
- **Correctif de sécurité** : le nettoyage des fichiers temporaires (entretien express et complet) ne suit plus jamais les jonctions ni les liens symboliques. Avec Windows PowerShell 5.1, un lien placé dans un dossier Temp pouvait faire effacer le contenu du dossier visé. Les liens sont désormais laissés en place, sans être suivis. Le mode diagnostic n'était pas concerné.

## 3.4 — 07/12/2026
- Une nouvelle version de Windows proposée en option (ex. « Windows 11, version 26H2 ») n'est plus comptée comme une mise à jour en retard, et n'est jamais installée automatiquement. Les mises à jour Windows à installer sont nommées.
- Conseil pour les logiciels à mettre à jour : passer par l'entretien complet ou le site de l'éditeur (plus de « menu Aide » pour des composants qui n'en ont pas).
- Note : un point urgent limite désormais la note à 74 (« Correct ») au lieu de 59.
- Historique : un problème trouvé pendant un entretien (ex. mise à jour d'un logiciel impossible) n'est plus annoncé « Résolu » après un simple diagnostic.
- La licence (GPL-3.0) est jointe au ZIP.

## 3.3 — 07/12/2026
- Le site passe sur **2bib.fr** ; l'outil y vérifie les nouvelles versions.
- Aucune autre modification.

## 3.2 — 06/12/2026
- Nouveau nom : **2bib Check-up** (ancien nom de code : Révision). L'historique des passages précédents est repris automatiquement.
- Nouvelle présentation du rapport (HTML et PDF) et de la console.
- Historique : une recommandation dont seul le détail change n'apparaît plus à la fois en « Résolu » et en « Nouveau ».

## 3.1 — 01/12/2026
- Vérification des nouvelles versions au lancement (rien n'est envoyé).
- Nouveau mode **Entretien express**.
- Le rapport s'adresse à vous, se lit sur téléphone et donne un seul chiffre d'espace libéré.
- Programmes au démarrage classés selon leur éditeur signé (fin des faux « à vérifier »).
- Nombreuses corrections : PDF parfois annoncé à tort comme non créé, mises à jour de Defender comptées comme mises à jour Windows, éditeur des certificats, mémoire affichée (31 Go au lieu de 32), erreurs PowerShell brutes dans le rapport.

## 3.0 — 25/11/2026
- Pilotes et stabilité, vérification des signatures, réglages de sécurité, note sur 100, historique, rapport PDF.
