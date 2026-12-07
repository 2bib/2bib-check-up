<?php
// 2bib.fr - formulaire de contact.
// Envoie le message par SMTP authentifié (messagerie Hostinger).
// Les identifiants sont dans ../contact-config.php, HORS du dossier public
// (domains/2bib.fr/contact-config.php) : un redéploiement du site ne l'efface pas.

declare(strict_types=1);
date_default_timezone_set('Europe/Paris');

header('Content-Type: text/html; charset=utf-8');
header('X-Robots-Tag: noindex');
header('Cache-Control: no-store');
header('X-Content-Type-Options: nosniff');
header('Referrer-Policy: same-origin');

const SUJETS = ['Question', "Problème avec l'outil", 'Idée ou suggestion', 'Autre'];
const MAX_PAR_HEURE = 3;      // par adresse IP
const MAX_PAR_JOUR_IP = 8;    // par adresse IP
const MAX_PAR_JOUR_TOTAL = 60; // tout le site

function h(string $t): string { return htmlspecialchars($t, ENT_QUOTES | ENT_SUBSTITUTE, 'UTF-8'); }

function afficher(bool $ok, string $titre, string $texte, int $code = 200): void {
    http_response_code($code);
    $classe = $ok ? 'resultat' : 'resultat erreur';
    $etat = $ok ? 'Envoyé' : 'Non envoyé';
    $retour = $ok
        ? '<p><a href="./">Retour à l\'accueil</a></p>'
        : '<p>Utilisez le bouton « Retour » de votre navigateur pour retrouver votre texte, ou <a href="a-propos.html#contact">revenez au formulaire</a>.</p>';
    echo '<!DOCTYPE html><html lang="fr"><head><meta charset="utf-8">'
       . '<meta name="viewport" content="width=device-width, initial-scale=1">'
       . '<meta name="robots" content="noindex">'
       . '<title>' . h($titre) . ' · 2bib Check-up</title>'
       . '<link rel="icon" href="favicon.ico" sizes="any"><link rel="icon" href="favicon.svg" type="image/svg+xml">'
       . '<link rel="stylesheet" href="style.css"></head><body>'
       . '<header><div class="conteneur"><a class="logo" href="./" aria-label="2bib Check-up, accueil"><img src="logo.svg" width="1949" height="750" alt="2bib"></a>'
       . '<nav aria-label="Pages"><a href="./">Accueil</a><a href="a-propos.html">À propos</a><a href="mentions-legales.html">Mentions légales</a></nav></div></header>'
       . '<main class="page"><div class="conteneur"><div class="entete"><span class="releve">Contact</span><h1>' . h($titre) . '</h1></div>'
       . '<div class="' . $classe . '"><span class="etat">' . $etat . '</span><p>' . h($texte) . '</p>' . $retour . '</div></div></main>'
       . '<footer><div class="conteneur"><span>2bib Check-up · Fourni tel quel, sans garantie.</span>'
       . '<nav aria-label="Informations"><a href="a-propos.html">À propos et contact</a><a href="mentions-legales.html">Mentions légales et confidentialité</a><a href="https://github.com/2bib/2bib-check-up" rel="noopener">Code source (GitHub)</a></nav></div></footer>'
       . '</body></html>';
    exit;
}

function une_ligne(string $t, int $max): string {
    $t = preg_replace('/[\x00-\x1F\x7F]+/u', ' ', $t) ?? '';
    return trim(mb_substr(trim($t), 0, $max, 'UTF-8'));
}

// ---------- Limitation des envois (empreinte d'IP, 24 h) ----------
function limite_atteinte(string $dossier, string $sel): bool {
    if (!is_dir($dossier) && !@mkdir($dossier, 0700, true)) { return false; } // pas bloquant
    $maintenant = time();
    // ménage : fichiers de plus de 24 h
    foreach (glob($dossier . '/*.json') ?: [] as $f) {
        if ($maintenant - (int)@filemtime($f) > 86400) { @unlink($f); }
    }
    $ip = $_SERVER['REMOTE_ADDR'] ?? 'inconnue';
    $cle = hash('sha256', $sel . '|' . $ip . '|' . date('Y-m-d'));
    $verifier = function (string $fichier, int $parHeure, int $parJour) use ($maintenant): bool {
        $liste = is_file($fichier) ? (json_decode((string)@file_get_contents($fichier), true) ?: []) : [];
        $liste = array_values(array_filter($liste, fn($t) => is_int($t) && $maintenant - $t < 86400));
        $derniereHeure = count(array_filter($liste, fn($t) => $maintenant - $t < 3600));
        if ($derniereHeure >= $parHeure || count($liste) >= $parJour) { return true; }
        $liste[] = $maintenant;
        @file_put_contents($fichier, json_encode($liste), LOCK_EX);
        return false;
    };
    if ($verifier($dossier . '/total.json', PHP_INT_MAX, MAX_PAR_JOUR_TOTAL)) { return true; }
    return $verifier($dossier . '/' . $cle . '.json', MAX_PAR_HEURE, MAX_PAR_JOUR_IP);
}

// ---------- Client SMTP minimal (SSL implicite, port 465) ----------
function smtp_lire($flux): string {
    $reponse = '';
    while (($ligne = fgets($flux, 1024)) !== false) {
        $reponse .= $ligne;
        if (strlen($ligne) < 4 || $ligne[3] === ' ') { break; }
    }
    return $reponse;
}
function smtp_commande($flux, ?string $commande, int $attendu, ?string $libelle = null): void {
    // $libelle : ce qui est écrit dans le journal à la place de la commande (jamais les identifiants).
    if ($commande !== null) { fwrite($flux, $commande . "\r\n"); }
    $r = smtp_lire($flux);
    if ((int)substr($r, 0, 3) !== $attendu) {
        throw new RuntimeException('SMTP ' . ($libelle ?? $commande ?? '[connexion]') . ' -> ' . trim($r));
    }
}
function smtp_envoyer(array $cfg, string $de, string $a, string $donnees): void {
    $chiffrement = $cfg['chiffrement'] ?? 'ssl';
    $cible = ($chiffrement === 'ssl' ? 'ssl://' : 'tcp://') . $cfg['smtp_hote'] . ':' . (int)$cfg['smtp_port'];
    $contexte = stream_context_create(['ssl' => ['verify_peer' => true, 'verify_peer_name' => true]]);
    $flux = @stream_socket_client($cible, $errno, $errstr, 15, STREAM_CLIENT_CONNECT, $contexte);
    if (!$flux) { throw new RuntimeException("Connexion SMTP impossible : $errstr ($errno)"); }
    stream_set_timeout($flux, 20);
    try {
        smtp_commande($flux, null, 220);
        smtp_commande($flux, 'EHLO 2bib.fr', 250);
        smtp_commande($flux, 'AUTH LOGIN', 334);
        smtp_commande($flux, base64_encode($cfg['smtp_utilisateur']), 334, '[utilisateur]');
        smtp_commande($flux, base64_encode($cfg['smtp_mot_de_passe']), 235, '[mot de passe]');
        smtp_commande($flux, 'MAIL FROM:<' . $de . '>', 250);
        smtp_commande($flux, 'RCPT TO:<' . $a . '>', 250);
        smtp_commande($flux, 'DATA', 354);
        fwrite($flux, $donnees . "\r\n.\r\n");
        smtp_commande($flux, null, 250, '[fin du message]');
        fwrite($flux, "QUIT\r\n");
    } finally {
        fclose($flux);
    }
}
function entete_utf8(string $t): string { return '=?UTF-8?B?' . base64_encode($t) . '?='; }

// ---------- Traitement ----------
if (($_SERVER['REQUEST_METHOD'] ?? '') !== 'POST') {
    header('Location: a-propos.html#contact', true, 303);
    exit;
}

$fichierConfig = dirname(__DIR__) . '/contact-config.php';
if (!is_file($fichierConfig)) {
    error_log('contact.php : fichier de configuration absent (' . $fichierConfig . ')');
    afficher(false, 'Formulaire indisponible', 'Le formulaire est momentanément indisponible. Merci de réessayer plus tard.', 503);
}
$cfg = require $fichierConfig;

// Piège à robots : champ invisible rempli -> on fait comme si c'était envoyé.
if (trim((string)($_POST['site_web'] ?? '')) !== '') {
    afficher(true, 'Message envoyé', 'Merci, votre message a bien été envoyé.');
}

$prenom  = une_ligne((string)($_POST['prenom'] ?? ''), 60);
$email   = une_ligne((string)($_POST['email'] ?? ''), 254);
$sujet   = (string)($_POST['sujet'] ?? '');
$message = str_replace(["\r\n", "\r"], "\n", trim((string)($_POST['message'] ?? '')));
$message = preg_replace('/[\x00-\x08\x0B\x0C\x0E-\x1F\x7F]/u', '', $message) ?? '';

if (!in_array($sujet, SUJETS, true)) { $sujet = 'Autre'; }
if ($email === '' || !filter_var($email, FILTER_VALIDATE_EMAIL)) {
    afficher(false, 'Adresse e-mail invalide', "L'adresse e-mail saisie n'est pas valide. Elle sert uniquement à vous répondre.", 422);
}
$longueur = mb_strlen($message, 'UTF-8');
if ($longueur < 10) {
    afficher(false, 'Message trop court', 'Le message doit faire au moins 10 caractères.', 422);
}
if ($longueur > 5000) {
    afficher(false, 'Message trop long', 'Le message doit faire au plus 5 000 caractères.', 422);
}
if (preg_match_all('~(https?://|www\.)~i', $message) > 3) {
    afficher(false, 'Trop de liens', 'Votre message contient trop de liens. Merci de les retirer ou de les limiter à trois.', 422);
}

$dossierLimites = dirname(__DIR__) . '/contact-limites';
if (limite_atteinte($dossierLimites, (string)($cfg['sel'] ?? ''))) {
    afficher(false, 'Trop de messages', 'Trop de messages ont été envoyés depuis votre connexion. Merci de réessayer plus tard.', 429);
}

$de = (string)$cfg['smtp_utilisateur'];
$a  = (string)$cfg['destinataire'];
$domaineDe = substr((string)strrchr($de, '@'), 1) ?: '2bib.fr';
$objet = '[2bib] ' . $sujet . ($prenom !== '' ? ' - ' . $prenom : '');
$corps = "Message envoyé depuis le formulaire de https://2bib.fr\n\n"
       . 'Prénom : ' . ($prenom !== '' ? $prenom : '(non indiqué)') . "\n"
       . 'E-mail : ' . $email . "\n"
       . 'Sujet  : ' . $sujet . "\n"
       . 'Date   : ' . date('d/m/Y H:i') . "\n\n"
       . "----------------------------------------\n"
       . $message . "\n"
       . "----------------------------------------\n"
       . "Répondre à ce message répond directement à l'expéditeur.\n";
$corps = str_replace("\n", "\r\n", $corps);

$entetes = [
    'Date: ' . date(DATE_RFC2822),
    'From: ' . entete_utf8('Formulaire 2bib.fr') . ' <' . $de . '>',
    'To: <' . $a . '>',
    'Reply-To: <' . $email . '>',
    'Subject: ' . entete_utf8($objet),
    'Message-ID: <' . bin2hex(random_bytes(12)) . '@' . $domaineDe . '>',
    'MIME-Version: 1.0',
    'Content-Type: text/plain; charset=UTF-8',
    'Content-Transfer-Encoding: base64',
    'X-Mailer: 2bib-contact',
];
$donnees = implode("\r\n", $entetes) . "\r\n\r\n" . rtrim(chunk_split(base64_encode($corps), 76, "\r\n"));

try {
    smtp_envoyer($cfg, $de, $a, $donnees);
} catch (Throwable $e) {
    error_log('contact.php : ' . $e->getMessage());
    afficher(false, 'Envoi impossible', "Le message n'a pas pu être envoyé à cause d'un problème technique. Merci de réessayer plus tard.", 502);
}

afficher(true, 'Message envoyé', 'Merci, votre message a bien été envoyé. Vous recevrez une réponse à l\'adresse indiquée.');
