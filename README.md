# 2bib Check-up

**Le bilan de santé de votre PC.** Outil gratuit de diagnostic et d'entretien des PC Windows 10 et 11.

Site officiel et téléchargement : **https://2bib.fr**

2bib Check-up n'utilise que des outils déjà présents dans Windows (SFC, DISM, chkdsk, Nettoyage de disque, Microsoft Defender, Windows Update, winget, vérification des signatures). Il ne s'installe pas, n'envoie aucune donnée et produit un rapport clair (HTML + PDF) avec une note sur 100.

Ce dépôt contient le code exact de l'outil distribué sur 2bib.fr, pour que chacun puisse vérifier ce qu'il fait avant de le lancer.

## Ce que fait l'outil

Trois modes, choisis au lancement :

| Mode | Durée indicative | Ce qui se passe |
|---|---|---|
| 1. Diagnostic | ≈ 5 min | Lecture seule : aucune modification du système. |
| 2. Entretien express | ≈ 15 min | Point de restauration, mise à jour de l'antivirus et analyse rapide, fichiers inutiles, optimisation du disque. |
| 3. Entretien complet | 1 h ou plus | Comme l'express, plus réparation des fichiers système (DISM, SFC, chkdsk), mises à jour Windows et logiciels (sur accord), nettoyage des anciennes mises à jour, analyse antivirus complète (sur accord). |

Le diagnostic couvre : ordinateur et disques (état, espace), version de Windows, pilotes et stabilité (périphériques en erreur, écrans bleus, arrêts brutaux), sécurité (antivirus, pare-feu, sauvegarde, BitLocker, contrôle de compte…), logiciels indésirables, mises à jour disponibles et programmes lancés au démarrage (avec vérification de leur signature).

## Règles de sécurité

- **Rien de personnel n'est supprimé sans votre accord.** Le dossier Téléchargements n'est jamais touché ; la corbeille seulement si vous le demandez.
- **Le mode Diagnostic ne modifie pas le système.** Seul l'historique des notes est enregistré dans `C:\ProgramData\2bib-check-up`.
- **Un point de restauration est créé avant tout entretien.**
- **Arrêt si BitLocker est actif sans clé de récupération.**
- **Chaque étape longue a une durée maximale.**
- **Aucun nettoyeur de registre, aucun « boost », aucune mise à jour de pilotes à l'aveugle.** En cas de doute, l'outil signale plutôt qu'il n'agit.
- **Aucune donnée ne quitte le PC.** La seule lecture réseau propre à l'outil est `https://2bib.fr/version.json` (vérification de nouvelle version, rien n'est envoyé). Internet sert aussi à Windows Update, winget, DISM et aux définitions de Defender.

## Utilisation

1. Téléchargez le ZIP sur [2bib.fr](https://2bib.fr) (ou dans les [Releases](../../releases) de ce dépôt : c'est le même fichier).
2. Extrayez-le (clic droit > Extraire tout).
3. Double-cliquez sur `2bib-check-up.bat` et acceptez les droits administrateur.

Le script n'est pas signé : sur certains PC, Windows affiche « Windows a protégé votre ordinateur ». Cliquez sur « Informations complémentaires » puis « Exécuter quand même ».

### Vérifier le fichier téléchargé

Dans PowerShell :

```powershell
Get-FileHash "$env:USERPROFILE\Downloads\2bib-check-up-v3.4.2.zip" -Algorithm SHA256
```

(remplacez 3.4.2 par la version téléchargée). L'empreinte attendue est indiquée sous le bouton de téléchargement de [2bib.fr](https://2bib.fr) et dans la Release correspondante de ce dépôt : les deux doivent être identiques au résultat.

## Contenu du dépôt

```
outil/     L'outil, tel que distribué dans le ZIP
  2bib-check-up.bat     Lanceur (demande les droits administrateur, lance PowerShell 5.1)
  2bib-check-up.ps1     Le script complet
  guide-manuel.txt      Mode d'emploi et procédure manuelle de secours
  ressources/           Polices Geist (licence OFL) intégrées au rapport
site/      Le site 2bib.fr (HTML/CSS statique + formulaire de contact en PHP)
serveur/   Modèle de configuration du formulaire (sans identifiants)
```

Le ZIP de l'outil n'est pas versionné ici : il est joint à chaque [Release](../../releases).

### Notes techniques

- Windows PowerShell 5.1 uniquement (présent sur tous les Windows 10 et 11), aucune dépendance.
- `2bib-check-up.ps1` doit rester en **UTF-8 avec BOM** et fins de ligne **CRLF** (sans BOM, PowerShell 5.1 casse les accents). `2bib-check-up.bat` reste en ASCII et CRLF. Le fichier `.gitattributes` empêche Git de les modifier.

## Signaler un problème

Ouvrez une [issue](../../issues) ou utilisez le formulaire de contact de [2bib.fr](https://2bib.fr/a-propos.html#contact). Joignez si possible le rapport (`.html`) et le journal (`.txt`) du dossier `rapports\` en retirant ce que vous ne voulez pas partager.

## Licence

Code : [GNU GPL v3](LICENSE). Vous pouvez lire, utiliser, modifier et redistribuer ce code ; toute version modifiée distribuée doit rester sous GPL v3, avec son code source.

Polices Geist : [SIL Open Font License 1.1](outil/ressources/OFL.txt).

Le nom « 2bib », « 2bib Check-up » et le logo ne sont pas couverts par la licence du code : une version modifiée doit porter un autre nom.

L'outil est fourni tel quel, sans garantie (voir la licence et les [mentions légales](https://2bib.fr/mentions-legales.html)).
