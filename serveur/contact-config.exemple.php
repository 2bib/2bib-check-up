<?php
// Configuration du formulaire de contact de 2bib.fr.
// A ENREGISTRER SOUS : domains/2bib.fr/contact-config.php
// (a cote du dossier public_html, PAS dedans).
// Le vrai fichier (avec le mot de passe) ne doit jamais etre publie.
return [
    'smtp_hote'         => 'smtp.hostinger.com',
    'smtp_port'         => 465,
    'chiffrement'       => 'ssl',
    'smtp_utilisateur'  => 'formulaire@exemple.fr',          // boite d'envoi dediee
    'smtp_mot_de_passe' => 'METTRE-ICI-LE-MOT-DE-PASSE',     // mot de passe de cette boite
    'destinataire'      => 'contact@exemple.fr',              // ou arrivent les messages
    'sel'               => 'METTRE-ICI-40-CARACTERES-AU-HASARD', // pour l'empreinte des IP
];
