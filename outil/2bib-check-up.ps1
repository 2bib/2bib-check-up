# =====================================================================
#  2BIB CHECK-UP - diagnostic et entretien des PC Windows (10 et 11)
#  (ancien nom de code : Révision)
#  Ne pas lancer directement : double-cliquer sur 2bib-check-up.bat
#  Prévu pour Windows PowerShell 5.1 (présent sur tous les Windows).
# =====================================================================

$ErrorActionPreference = 'Continue'
$VersionScript = '3.4.2'
$NomOutil = '2bib Check-up'
$UrlSite = 'https://2bib.fr'
$debut = Get-Date

# ---------- Vérification administrateur ----------
$estAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $estAdmin) {
    Write-Host "Ce script doit être lancé en administrateur (utiliser 2bib-check-up.bat)." -ForegroundColor Red
    Read-Host "Appuyez sur Entrée pour quitter"
    exit 1
}

# ---------- Dossier des rapports (à côté du script, sinon sur le Bureau) ----------
$horodatage = Get-Date -Format 'yyyy-MM-dd_HH-mm'
$bureau = [Environment]::GetFolderPath('Desktop')
$dossierRapports = Join-Path $PSScriptRoot 'rapports'
try {
    New-Item -ItemType Directory -Path $dossierRapports -Force -ErrorAction Stop | Out-Null
    $test = Join-Path $dossierRapports 'test.tmp'
    Set-Content -Path $test -Value 'ok' -ErrorAction Stop
    Remove-Item $test -Force
} catch {
    $dossierRapports = Join-Path $bureau 'rapports-2bib-check-up'
    New-Item -ItemType Directory -Path $dossierRapports -Force | Out-Null
}
$journal = Join-Path $dossierRapports "$($env:COMPUTERNAME)_$horodatage.txt"

# =====================================================================
#  FONCTIONS
# =====================================================================
$Diag    = [ordered]@{}
$Recos   = New-Object System.Collections.Generic.List[object]
$Actions = New-Object System.Collections.Generic.List[object]
$Demarrage    = New-Object System.Collections.Generic.List[object]
$Indesirables = @()
$MajWindows   = @()
$MajLogiciels = @()
$MajRestantes = @()
$wingetLu     = $false
$PilotesWU    = $null
$FacultativesWU = @()
$PeripheriquesErreur = @()
$Evolution = @(); $Resolus = @(); $Nouveaux = @(); $Reportees = @(); $datePrecTxt = $null

# Titre d'étape (identité v2) : carré bleu, titre en capitales, heure à droite, filet
function Etape([string]$titre) {
    $t = ($titre -replace ' - ', ' · ').ToUpper()
    Write-Host ''
    Write-Host '  ' -NoNewline
    Write-Host '■ ' -ForegroundColor Blue -NoNewline
    Write-Host $t.PadRight(56) -ForegroundColor White -NoNewline
    Write-Host (Get-Date -Format 'HH:mm') -ForegroundColor DarkGray
    Write-Host ('  ' + ('─' * 62)) -ForegroundColor DarkGray
}
function Info([string]$m) { Write-Host "  $m" }

# Constat du diagnostic. Etat : ok / alerte / grave / info
function D([string]$section, [string]$label, [string]$valeur, [string]$etat = 'info') {
    if (-not $script:Diag.Contains($section)) { $script:Diag[$section] = New-Object System.Collections.Generic.List[object] }
    $script:Diag[$section].Add([pscustomobject]@{ Label = $label; Valeur = $valeur; Etat = $etat })
    $couleur = switch ($etat) { 'ok' { 'Green' } 'alerte' { 'Yellow' } 'grave' { 'Red' } default { 'Gray' } }
    Write-Host ("  {0,-24}: {1}" -f $label, $valeur) -ForegroundColor $couleur
}
# Recommandation. Priorité : 1 urgent / 2 conseillé / 3 optionnel
function Reco([int]$priorite, [string]$texte) {
    $script:Recos.Add([pscustomobject]@{ Priorite = $priorite; Texte = $texte })
    $couleur = switch ($priorite) { 1 { 'Red' } 2 { 'Yellow' } default { 'Gray' } }
    Write-Host "  [!] $texte" -ForegroundColor $couleur
}
# Action effectuée. Statut : ok / alerte / echec / ignore
function Action([string]$nom, [string]$statut, [string]$detail) {
    $script:Actions.Add([pscustomobject]@{ Nom = $nom; Statut = $statut; Detail = $detail })
    switch ($statut) {
        'ok'     { Write-Host "  [OK] $nom : $detail" -ForegroundColor Green }
        'alerte' { Write-Host "  [!]  $nom : $detail" -ForegroundColor Yellow }
        'echec'  { Write-Host "  [X]  $nom : $detail" -ForegroundColor Red }
        default  { Write-Host "  [-]  $nom : $detail" -ForegroundColor Gray }
    }
}
function Demander([string]$q) {
    do { $r = (Read-Host "  $q (O/N)").Trim().ToUpper() } until ($r -eq 'O' -or $r -eq 'N')
    return ($r -eq 'O')
}
$lettre = $env:SystemDrive.TrimEnd(':')
function EspaceLibreGo { [math]::Round((Get-PSDrive $lettre).Free / 1GB, 1) }
# Nombre à la française (virgule décimale) : "$x" utiliserait toujours un point
$cultureFr = [Globalization.CultureInfo]::GetCultureInfo('fr-FR')
function Nombre-Fr($n) { ([double]$n).ToString('0.0', $script:cultureFr) }

# Affiche « toujours en cours » à 1 min puis toutes les 2 min (et pas plus souvent)
function Afficher-Progression($t0, [int]$Minutes, [int]$dernier) {
    $m = [int][math]::Floor(((Get-Date) - $t0).TotalMinutes)
    if ($m -ge 1 -and $m -ne $dernier -and ($m -eq 1 -or $m % 2 -eq 0)) {
        Write-Host "  ... toujours en cours, depuis $m min (maximum $Minutes min)" -ForegroundColor DarkGray
        return $m
    }
    return $dernier
}

# Lance un programme avec une durée maximale (le tue s'il la dépasse)
function Lancer-Exe {
    param([string]$Exe, [string]$Arguments, [int]$Minutes, [switch]$Capture)
    $params = @{ FilePath = $Exe; ArgumentList = $Arguments; PassThru = $true; NoNewWindow = $true }
    $fichierSortie = $null
    if ($Capture) { $fichierSortie = [IO.Path]::GetTempFileName(); $params.RedirectStandardOutput = $fichierSortie }
    try { $p = Start-Process @params -ErrorAction Stop }
    catch { return [pscustomobject]@{ Fini = $false; Code = $null; Sortie = ''; Erreur = $_.Exception.Message } }
    $null = $p.Handle   # nécessaire pour récupérer le code de sortie
    $t0 = Get-Date
    $limite = $t0.AddMinutes($Minutes)
    $fini = $false
    $dernier = 0
    while (-not $fini -and (Get-Date) -lt $limite) {
        $fini = $p.WaitForExit(15000)
        if (-not $fini -and $Capture) { $dernier = Afficher-Progression $t0 $Minutes $dernier }
    }
    if (-not $fini) { & taskkill.exe /PID $p.Id /T /F 2>&1 | Out-Null }
    $texte = ''
    if ($fichierSortie -and (Test-Path $fichierSortie)) {
        $brut = [IO.File]::ReadAllBytes($fichierSortie)
        if ($brut.Length -gt 1 -and ($brut[1] -eq 0 -or $brut[0] -eq 0xFF)) {
            $texte = [Text.Encoding]::Unicode.GetString($brut)
        } else {
            $texte = [Text.Encoding]::GetEncoding([Globalization.CultureInfo]::CurrentCulture.TextInfo.OEMCodePage).GetString($brut)
        }
        $texte = $texte -replace "`0", ''
        Remove-Item $fichierSortie -Force -ErrorAction SilentlyContinue
    }
    $code = $null
    if ($fini) { $code = $p.ExitCode }
    $erreur = $null
    if (-not $fini) { $erreur = "délai dépassé ($Minutes min), opération arrêtée" }
    [pscustomobject]@{ Fini = $fini; Code = $code; Sortie = $texte; Erreur = $erreur }
}

# Lance un bloc PowerShell en arrière-plan avec une durée maximale
function Lancer-Job {
    param([scriptblock]$Bloc, [int]$Minutes, [object[]]$Params = @())
    if ($Params.Count -gt 0) { $j = Start-Job -ScriptBlock $Bloc -ArgumentList $Params }
    else { $j = Start-Job -ScriptBlock $Bloc }
    $t0 = Get-Date
    $limite = $t0.AddMinutes($Minutes)
    $termine = $null
    $dernier = 0
    while (-not $termine -and (Get-Date) -lt $limite) {
        $termine = Wait-Job $j -Timeout 15
        if (-not $termine) { $dernier = Afficher-Progression $t0 $Minutes $dernier }
    }
    if (-not $termine) {
        Stop-Job $j -ErrorAction SilentlyContinue
        Remove-Job $j -Force -ErrorAction SilentlyContinue
        return [pscustomobject]@{ Fini = $false; Resultat = $null; Erreur = "délai dépassé ($Minutes min), opération arrêtée" }
    }
    $erreurs = $null
    $res = Receive-Job $j -ErrorVariable erreurs -ErrorAction SilentlyContinue
    Remove-Job $j -Force -ErrorAction SilentlyContinue
    $msg = $null
    if ($erreurs) {
        $e1 = $erreurs | Select-Object -First 1
        Write-Host "  (détail technique : $((($e1 | Out-String) -replace '\s+', ' ').Trim()))" -ForegroundColor DarkGray
        $msg = (([string]$e1.Exception.Message) -split "`r?`n" | Where-Object { $_.Trim() } | Select-Object -First 1)
        if (-not $msg) { $msg = 'erreur inconnue' }
        $code = $null
        if ($e1.FullyQualifiedErrorId -match 'HRESULT (0x[0-9A-Fa-f]{8})') { $code = $Matches[1] }
        elseif ($e1.Exception.HResult) { $code = '0x{0:X8}' -f $e1.Exception.HResult }
        if ($code) { $msg = "$msg ($code)" }
    }
    [pscustomobject]@{ Fini = $true; Resultat = ($res | Select-Object -Last 1); Erreur = $msg }
}

# Liste des mises à jour de logiciels disponibles via winget
$winget = (Get-Command winget -ErrorAction SilentlyContinue).Source
function Winget-ListeMaj {
    if (-not $winget) { return $null }
    $enc = [Console]::OutputEncoding
    [Console]::OutputEncoding = [Text.Encoding]::UTF8
    $lignes = & $winget upgrade --accept-source-agreements 2>$null
    [Console]::OutputEncoding = $enc
    $lignes = @($lignes | ForEach-Object { ($_ -split "`r")[-1] })
    $iSep = -1
    for ($i = 0; $i -lt $lignes.Count; $i++) { if ($lignes[$i] -match '^-{10,}') { $iSep = $i; break } }
    if ($iSep -lt 1) { return @() }
    $pos = @([regex]::Matches($lignes[$iSep - 1], '\S+') | ForEach-Object { $_.Index })
    if ($pos.Count -lt 4) { return @() }
    $liste = @()
    for ($i = $iSep + 1; $i -lt $lignes.Count; $i++) {
        $l = $lignes[$i]
        if ($l.Trim() -eq '') { break }
        if ($l.Length -le $pos[3]) { continue }
        $nom = $l.Substring(0, $pos[1]).Trim()
        $id  = $l.Substring($pos[1], $pos[2] - $pos[1]).Trim()
        $ver = $l.Substring($pos[2], $pos[3] - $pos[2]).Trim()
        if ($pos.Count -gt 4 -and $l.Length -gt $pos[4]) { $dispo = $l.Substring($pos[3], $pos[4] - $pos[3]).Trim() }
        else { $dispo = $l.Substring($pos[3]).Trim() }
        if ($id -match '^[\w\.\-\+]+$') {
            # (l) winget colle parfois la version au nom (« SteelSeries GG 124.0.0 ») : on la retire
            if ($ver -and $nom.Length -gt $ver.Length + 1 -and $nom.EndsWith(" $ver")) { $nom = $nom.Substring(0, $nom.Length - $ver.Length - 1).Trim() }
            $liste += [pscustomobject]@{ Nom = $nom; Id = $id; Version = $ver; Dispo = $dispo }
        }
    }
    return $liste
}

# (o) Versions d'une mise à jour de logiciel pour l'affichage. winget écrit « < 175.2 » ou « Unknown »
# quand il ne connaît pas la version installée : on affiche alors seulement la nouvelle version.
function Texte-Versions($m, [string]$fleche = '→') {
    $v = [string]$m.Version
    if (-not $v -or $v -match '^[<>]' -or $v -match '^(Unknown|Inconnu|Inconnue)$') { return "nouvelle version $($m.Dispo)" }
    return "$v $fleche $($m.Dispo)"
}

# Recherche (et éventuellement installation) des mises à jour Windows
$blocWU = {
    param([bool]$Installer, [bool]$Pilotes)
    $o = @{ Titres = @(); Pilotes = @(); Facultatives = @(); Code = $null; Reboot = $false; Erreur = $null }
    try {
        $s = New-Object -ComObject Microsoft.Update.Session
        $r = $s.CreateUpdateSearcher().Search("IsInstalled=0 and IsHidden=0")
        $coll = New-Object -ComObject Microsoft.Update.UpdateColl
        foreach ($u in $r.Updates) {
            # Définitions antivirus Defender : mises à jour plusieurs fois par jour et déjà vérifiées à part, on les ignore
            $estDefinition = ($u.Title -match '2267602')
            foreach ($cat in $u.Categories) { if ($cat.CategoryID -eq 'e0789628-ce08-4437-be74-2495b842f43b') { $estDefinition = $true } }
            if ($estDefinition) { continue }
            $estPilote = ($u.Type -eq 2)
            # Mises à jour facultatives : nouvelle version de Windows (catégorie « Upgrades », ex. « Windows 11, version 26H2 »)
            # ou mise à jour proposée seulement à la demande (BrowseOnly, ex. aperçus). Ni comptées en retard, ni installées.
            $estFacultative = $false
            if (-not $estPilote) {
                foreach ($cat in $u.Categories) { if ($cat.CategoryID -eq '3689bdc8-b205-4af4-8d4b-a63924c5e9d5') { $estFacultative = $true } }
                if ($u.Title -match '^Windows 1[01],? version \d{2}H\d|^Feature update|^Mise . jour de fonctionnalit') { $estFacultative = $true }
                try { if ($u.BrowseOnly) { $estFacultative = $true } } catch { }
            }
            if ($estFacultative) { $o.Facultatives += $u.Title; continue }
            if ($estPilote) { $o.Pilotes += $u.Title } else { $o.Titres += $u.Title }
            if ($Installer -and (-not $estPilote -or $Pilotes)) {
                if (-not $u.EulaAccepted) { $u.AcceptEula() }
                [void]$coll.Add($u)
            }
        }
        if ($Installer -and $coll.Count -gt 0) {
            $d = $s.CreateUpdateDownloader(); $d.Updates = $coll; [void]$d.Download()
            $inst = $s.CreateUpdateInstaller(); $inst.Updates = $coll
            $res = $inst.Install()
            $o.Code = $res.ResultCode
            $o.Reboot = $res.RebootRequired
        }
    } catch { $o.Erreur = $_.Exception.Message }
    [pscustomobject]$o
}

# ---------- Empêcher la mise en veille pendant l'entretien ----------
try {
    Add-Type -Namespace Win32 -Name Power -MemberDefinition '[DllImport("kernel32.dll")] public static extern uint SetThreadExecutionState(uint esFlags);' -ErrorAction Stop
    [Win32.Power]::SetThreadExecutionState([uint32]2147483649) | Out-Null
} catch { }

# =====================================================================
#  QUESTIONS AU DÉPART (ensuite tout tourne seul)
# =====================================================================
Clear-Host
try { $Host.UI.RawUI.WindowTitle = "$NomOutil v$VersionScript" } catch { }
# Bandeau (logo « sur bleu » : lettres blanches sur le bleu de la marque)
$vide = ' ' * 62
$gauche = '  2bib   CHECK-UP'
$droite = "v$VersionScript  "
Write-Host ''
Write-Host '  ' -NoNewline; Write-Host $vide -BackgroundColor Blue
Write-Host '  ' -NoNewline; Write-Host ($gauche + $droite.PadLeft(62 - $gauche.Length)) -BackgroundColor Blue -ForegroundColor White
Write-Host '  ' -NoNewline; Write-Host $vide -BackgroundColor Blue
Write-Host ''
Write-Host '  Le bilan de santé de votre PC' -ForegroundColor White
Write-Host '  Diagnostic et entretien de Windows 10 et 11, avec les outils de Windows' -ForegroundColor Gray
# Le trait : une ligne plate, un pic (carré bleu au sommet), un creux
Write-Host ''
Write-Host ('  ' + (' ' * 45)) -NoNewline; Write-Host '■' -ForegroundColor Blue
Write-Host ('  ' + ('─' * 44) + '/ \  /' + ('─' * 11)) -ForegroundColor White
Write-Host ('  ' + (' ' * 47) + '\/') -ForegroundColor White
Write-Host ''
Write-Host '  IMPORTANT : ne cliquez pas dans cette fenêtre pendant l''entretien,' -ForegroundColor Yellow
Write-Host '  ça met le script en pause. Si ça arrive, appuyez sur Entrée.' -ForegroundColor Yellow
Write-Host ''

# ---------- Vérification de mise à jour (aucune donnée envoyée) ----------
try {
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    $infoMaj = Invoke-RestMethod -Uri "$UrlSite/version.json" -TimeoutSec 5 -UseBasicParsing -ErrorAction Stop
    if ([version]$infoMaj.version -gt [version]$VersionScript) {
        Write-Host "  Nouvelle version disponible : $($infoMaj.version) (vous avez la $VersionScript)." -ForegroundColor Yellow
        Write-Host "  $UrlSite" -ForegroundColor Yellow
        if (Demander 'Ouvrir la page de téléchargement et quitter ?') { Start-Process $UrlSite; exit 0 }
        Write-Host ''
    }
} catch { }

$batterie = Get-CimInstance Win32_Battery -ErrorAction SilentlyContinue
if ($batterie -and ($batterie | Select-Object -First 1).BatteryStatus -eq 1) {
    Write-Host '  Le PC est sur batterie : branchez le chargeur.' -ForegroundColor Yellow
    Read-Host '  Appuyez sur Entrée une fois le chargeur branché'
}

Write-Host '  Que voulez-vous faire ?'
Write-Host '    1 = Diagnostic seul (aucune modification du système, environ 5 min)'
Write-Host '    2 = Entretien express (environ 15 min : nettoyage, analyse antivirus rapide, optimisation)'
Write-Host '    3 = Entretien complet (environ 1 h ou plus : express + réparation de Windows et mises à jour)'
do { $mode = (Read-Host '  Votre choix (1, 2 ou 3)').Trim() } until ($mode -eq '1' -or $mode -eq '2' -or $mode -eq '3')
$nettoyage = ($mode -ne '1')
$express = ($mode -eq '2')

# ---------- Contrôle BitLocker (chiffrement du disque) ----------
$blVolume = Get-CimInstance -Namespace 'root\cimv2\Security\MicrosoftVolumeEncryption' -ClassName Win32_EncryptableVolume -Filter "DriveLetter='$($env:SystemDrive)'" -ErrorAction SilentlyContinue
$blActif = ($blVolume -and $blVolume.ProtectionStatus -eq 1)
$blCles = @()
if ($blActif) {
    try { $blCles = @((Get-BitLockerVolume -MountPoint $env:SystemDrive -ErrorAction Stop).KeyProtector | Where-Object { $_.KeyProtectorType -eq 'RecoveryPassword' }) } catch { }
}
if ($nettoyage -and $blActif) {
    Write-Host ''
    Write-Host '  ATTENTION : le disque est chiffré avec BitLocker.' -ForegroundColor Red
    Write-Host '  Après certaines mises à jour ou réparations, Windows peut demander'
    Write-Host '  la CLÉ DE RÉCUPÉRATION au démarrage. Sans elle, les données sont perdues.'
    Write-Host ''
    if ($blCles.Count -eq 0) {
        Write-Host '  Aucune clé de récupération trouvée sur ce PC.' -ForegroundColor Red
        Write-Host '  Par sécurité, le script passe en mode DIAGNOSTIC SEUL.' -ForegroundColor Yellow
        $nettoyage = $false
    } else {
        foreach ($c in $blCles) { Write-Host "  Identifiant de la clé : $($c.KeyProtectorId)" }
        Write-Host '  Elle se trouve souvent sur votre compte Microsoft : https://account.microsoft.com/devices/recoverykey'
        Write-Host ''
        Write-Host '    1 = La clé est disponible (vérifiée), continuer'
        Write-Host '    2 = Afficher la clé à l''écran pour la noter maintenant'
        Write-Host '    3 = Passer en diagnostic seul'
        do { $c = (Read-Host '  Votre choix (1, 2 ou 3)').Trim() } until ($c -in '1', '2', '3')
        if ($c -eq '2') {
            Write-Host ''
            foreach ($k in $blCles) { Write-Host "  CLÉ DE RÉCUPÉRATION : $($k.RecoveryPassword)" -ForegroundColor Cyan }
            Write-Host '  (elle n''est enregistrée dans aucun rapport)' -ForegroundColor Gray
            Write-Host ''
            if (-not (Demander 'Avez-vous noté la clé en lieu sûr ?')) { $nettoyage = $false }
            Clear-Host
        } elseif ($c -eq '3') { $nettoyage = $false }
    }
}

# ---------- Questions du nettoyage ----------
$majChoisies = @()
if ($nettoyage) {
    Write-Host ''
    $qCorbeille = Demander 'Vider la corbeille ?'
    $qWU = $false; $qPilotes = $false; $qComplete = $false; $qReboot = $false
    if (-not $express) {
    $qWU        = Demander 'Installer les mises à jour Windows (peut être long) ?'
    $qPilotes   = $false
    if ($qWU) { $qPilotes = Demander 'Installer aussi les pilotes proposés par Windows Update (testés par Microsoft) ?' }
    if ($winget) {
        Write-Host '  Recherche des mises à jour de logiciels disponibles...'
        $MajLogiciels = @(Winget-ListeMaj)
        $wingetLu = $true
        if ($MajLogiciels.Count -gt 0) {
            Write-Host ''
            Write-Host '  Logiciels pouvant être mis à jour :'
            for ($i = 0; $i -lt $MajLogiciels.Count; $i++) {
                $m = $MajLogiciels[$i]
                Write-Host ("   {0,2}. {1}  ({2})" -f ($i + 1), $m.Nom, (Texte-Versions $m '->'))
            }
            Write-Host '  Laissez de côté les logiciels métier ou ceux que la personne veut garder dans leur version.' -ForegroundColor Gray
            do {
                $rep = (Read-Host '  Mettre à jour : T = tout, N = rien, ou numéros séparés par des virgules (ex : 1,3,4)').Trim().ToUpper()
                $valide = $true
                if ($rep -eq 'T') { $majChoisies = $MajLogiciels }
                elseif ($rep -eq 'N') { $majChoisies = @() }
                else {
                    $majChoisies = @()
                    foreach ($n in ($rep -split '[,; ]+' | Where-Object { $_ })) {
                        if ($n -match '^\d+$' -and [int]$n -ge 1 -and [int]$n -le $MajLogiciels.Count) { $majChoisies += $MajLogiciels[[int]$n - 1] }
                        else { $valide = $false }
                    }
                    if (-not $valide) { Write-Host '  Réponse non comprise, recommencez.' -ForegroundColor Yellow }
                }
            } until ($valide)
        } else { Write-Host '  Tous les logiciels gérés par winget sont à jour.' }
    }
    $qComplete = Demander 'Analyse antivirus COMPLÈTE à la fin (30 min à 3 h en plus) ?'
    $qReboot   = Demander 'Redémarrer automatiquement à la fin ?'
    }
}

Start-Transcript -Path $journal -Append | Out-Null
if ($express) { Info 'Mode : entretien express' } elseif ($nettoyage) { Info 'Mode : entretien complet' } else { Info 'Mode : diagnostic seul (aucune modification du système)' }

# =====================================================================
Etape 'DIAGNOSTIC - Ordinateur'
# =====================================================================
$cs   = Get-CimInstance Win32_ComputerSystem
$bios = Get-CimInstance Win32_BIOS
$cpu  = Get-CimInstance Win32_Processor | Select-Object -First 1
$os   = Get-CimInstance Win32_OperatingSystem

D 'Ordinateur' 'Nom' $env:COMPUTERNAME
$modele = ("$($cs.Manufacturer) $($cs.Model)").Trim()
if ($modele -match 'To Be Filled|System Product Name|System manufacturer|Default string|O\.E\.M') {
    $carteMere = Get-CimInstance Win32_BaseBoard -ErrorAction SilentlyContinue | Select-Object -First 1
    $modele = ("PC assemblé (carte mère $($carteMere.Manufacturer) $($carteMere.Product))").Trim()
}
D 'Ordinateur' 'Modèle' $modele
D 'Ordinateur' 'Processeur' (($cpu.Name -replace '\s+', ' ').Trim())

$anneeBios = $null
# Date du BIOS : pas affichée (elle change à chaque mise à jour du BIOS, ce n'est pas l'âge du PC).
# Elle ne sert qu'au conseil « PC de 8 ans ou plus » : un BIOS de 8 ans garantit un PC d'au moins 8 ans.
if ($bios.ReleaseDate) { $anneeBios = ([datetime]$bios.ReleaseDate).Year }

$barrettes = @(Get-CimInstance Win32_PhysicalMemory -ErrorAction SilentlyContinue)
# Capacité des barrettes si connue (TotalPhysicalMemory retire la mémoire réservée : 32 Go affichés 31)
$totalBarrettes = ($barrettes | Measure-Object -Property Capacity -Sum).Sum
if ($totalBarrettes -gt 0) { $ramGo = [math]::Round($totalBarrettes / 1GB) } else { $ramGo = [math]::Round($cs.TotalPhysicalMemory / 1GB) }
$emplacements = (Get-CimInstance Win32_PhysicalMemoryArray -ErrorAction SilentlyContinue | Measure-Object -Property MemoryDevices -Sum).Sum
$etatRam = 'ok'; if ($ramGo -lt 8) { $etatRam = 'alerte' }
$detailRam = "$ramGo Go"
if ($barrettes.Count -gt 0 -and $emplacements) { $detailRam += " ($($barrettes.Count) barrette(s) sur $emplacements emplacement(s))" }
D 'Ordinateur' 'Mémoire (RAM)' $detailRam $etatRam

$uptime = (Get-Date) - $os.LastBootUpTime
$etatUp = 'info'; if ($uptime.TotalDays -gt 14) { $etatUp = 'alerte' }
$joursUp = [int][math]::Floor($uptime.TotalDays)
$txtUp = switch ($joursUp) { 0 { "aujourd'hui" } 1 { 'hier' } default { "il y a $joursUp jours" } }
D 'Ordinateur' 'Dernier redémarrage' $txtUp $etatUp

# =====================================================================
Etape 'DIAGNOSTIC - Santé du matériel'
# =====================================================================
$disqueSysteme = $null
try { $disqueSysteme = (Get-Partition -DriveLetter $lettre -ErrorAction Stop | Get-Disk).Number } catch { }
$systemeSurHDD = $false
foreach ($d in Get-PhysicalDisk) {
    $rel = $d | Get-StorageReliabilityCounter -ErrorAction SilentlyContinue
    $type = switch ([string]$d.MediaType) { 'SSD' { 'SSD' } 'HDD' { 'disque dur classique' } default { 'type inconnu' } }
    if ([string]$d.BusType -eq 'NVMe') { $type = 'SSD NVMe' }
    $taille = [math]::Round($d.Size / 1GB)
    $etatFr = switch ([string]$d.HealthStatus) { 'Healthy' { 'bon' } 'Warning' { 'à surveiller' } 'Unhealthy' { 'défaillant' } default { [string]$d.HealthStatus } }
    $morceaux = @("$type, $taille Go", "état : $etatFr")
    # Beaucoup de SSD SATA renvoient 0 % même usés : on n'affiche l'usure que si elle est fiable
    if ($rel -and $null -ne $rel.Wear -and ($rel.Wear -gt 0 -or [string]$d.BusType -eq 'NVMe')) { $morceaux += "usure : $($rel.Wear) %" }
    if ($rel -and $rel.Temperature) { $morceaux += "$($rel.Temperature) °C" }
    $etat = 'ok'
    if ($d.HealthStatus -ne 'Healthy') { $etat = 'grave' } elseif ($rel -and $rel.Wear -ge 80) { $etat = 'alerte' }
    $estSysteme = ($null -ne $disqueSysteme -and [string]$d.DeviceId -eq [string]$disqueSysteme)
    $nomDisque = $d.FriendlyName; if ($estSysteme) { $nomDisque += ' (Windows)' }
    D 'Santé' "Disque $nomDisque" ($morceaux -join ' - ') $etat
    if ($d.HealthStatus -ne 'Healthy') { Reco 1 "Le disque $($d.FriendlyName) est en mauvais état : SAUVEGARDER LES DONNÉES IMMÉDIATEMENT, puis le remplacer." }
    elseif ($rel -and $rel.Wear -ge 80) { Reco 2 "Le SSD $($d.FriendlyName) est usé à $($rel.Wear) % : prévoir son remplacement." }
    if ($estSysteme -and [string]$d.MediaType -eq 'HDD') { $systemeSurHDD = $true }
}

$espaceAvant = EspaceLibreGo
$etatEsp = 'ok'; if ($espaceAvant -lt 15) { $etatEsp = 'alerte' }; if ($espaceAvant -lt 5) { $etatEsp = 'grave' }
D 'Santé' "Espace libre ($($env:SystemDrive))" "$(Nombre-Fr $espaceAvant) Go" $etatEsp
if ($espaceAvant -lt 15) { Reco 2 "Peu d'espace libre sur $($env:SystemDrive) ($(Nombre-Fr $espaceAvant) Go) : Windows ralentit et les mises à jour peuvent échouer." }

# Liens (jonctions, liens symboliques) : JAMAIS suivis ni supprimés. Sous Windows PowerShell 5.1,
# Remove-Item -Recurse sur un lien efface le contenu de sa cible : un lien posé dans un dossier Temp
# (par un logiciel ou par un autre compte du PC) pourrait faire effacer n'importe quel dossier.
function Est-Lien($element) { (($element.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) }
# Vrai si le dossier existe et qu'aucun dossier de son chemin n'est un lien
function Chemin-SansLien([string]$chemin) {
    try { $d = New-Object IO.DirectoryInfo $chemin } catch { return $false }
    if (-not $d.Exists) { return $false }
    while ($d.Parent) {
        if (Est-Lien $d) { return $false }
        $d = $d.Parent
    }
    return $true
}
# Parcourt un dossier sans jamais entrer dans un lien. Renvoie la taille des fichiers vus (octets).
# Avec $Supprimer : supprime les fichiers un par un, puis les dossiers devenus vides ; les liens restent en place.
function Parcourir-SansLien([string]$dossier, [bool]$Supprimer) {
    [int64]$total = 0
    try { $elements = @((New-Object IO.DirectoryInfo $dossier).GetFileSystemInfos()) } catch { return $total }
    foreach ($e in $elements) {
        if (Est-Lien $e) { continue }
        if ($e -is [IO.DirectoryInfo]) {
            $total += (Parcourir-SansLien $e.FullName $Supprimer)
            if ($Supprimer) { try { $e.Delete($false) } catch { } }
        } else {
            $total += $e.Length
            if ($Supprimer) {
                try {
                    if (($e.Attributes -band [IO.FileAttributes]::ReadOnly) -ne 0) { $e.Attributes = [IO.FileAttributes]::Normal }
                    $e.Delete()
                } catch { }
            }
        }
    }
    return $total
}

$dossiersTemp = @("$env:SystemRoot\Temp")
$dossiersTemp += @(Get-ChildItem "$env:SystemDrive\Users" -Directory -ErrorAction SilentlyContinue |
    ForEach-Object { Join-Path $_.FullName 'AppData\Local\Temp' })
$dossiersTemp = @($dossiersTemp | Where-Object { Test-Path -LiteralPath $_ } | Where-Object {
    if (Chemin-SansLien $_) { $true } else { Write-Host "  Dossier temporaire ignoré (son chemin contient un lien) : $_" -ForegroundColor DarkGray; $false }
})
$tailleTemp = 0
foreach ($t in $dossiersTemp) { $tailleTemp += (Parcourir-SansLien $t $false) }
D 'Santé' 'Fichiers temporaires' "$(Nombre-Fr ([math]::Round($tailleTemp / 1GB, 1))) Go"

if ($batterie) {
    $rapportBatterie = Join-Path $dossierRapports "$($env:COMPUTERNAME)_batterie_$horodatage.html"
    powercfg /batteryreport /output "$rapportBatterie" | Out-Null
    try {
        $plein  = (Get-CimInstance -Namespace root\wmi -ClassName BatteryFullChargedCapacity -ErrorAction Stop | Select-Object -First 1).FullChargedCapacity
        $origin = (Get-CimInstance -Namespace root\wmi -ClassName BatteryStaticData -ErrorAction Stop | Select-Object -First 1).DesignedCapacity
        if ($origin -gt 0) {
            $pct = [math]::Round($plein / $origin * 100)
            $etatBat = 'ok'; if ($pct -lt 60) { $etatBat = 'alerte' }
            D 'Santé' 'Batterie' "$pct % de sa capacité d'origine" $etatBat
            if ($pct -lt 60) { Reco 2 "La batterie ne tient plus que $pct % de sa capacité d'origine : la remplacer si l'autonomie gêne." }
        }
    } catch { D 'Santé' 'Batterie' 'voir le rapport batterie dans le dossier rapports' }
}

# =====================================================================
Etape 'DIAGNOSTIC - Windows'
# =====================================================================
$cv = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction SilentlyContinue
$build = [int]$os.BuildNumber
$estWin11 = $build -ge 22000
$nomWin = 'Windows 10'; if ($estWin11) { $nomWin = 'Windows 11' }
$edition = ($os.Caption -replace 'Microsoft ', '')
$etatWin = 'ok'
if (-not $estWin11) { $etatWin = 'grave' } elseif ($build -lt 26200) { $etatWin = 'alerte' }
D 'Windows' 'Version' "$edition $($cv.DisplayVersion) (build $build)" $etatWin

$compat = $null
if (-not $estWin11) {
    Reco 1 'Windows 10 ne reçoit plus de mises à jour de sécurité gratuites depuis octobre 2026 : passer à Windows 11 si le PC est compatible, sinon envisager son remplacement.'
    # Estimation de la compatibilité Windows 11
    $raisons = @(); $corrigeables = @()
    try {
        $tpm = Get-CimInstance -Namespace 'root\cimv2\Security\MicrosoftTpm' -ClassName Win32_Tpm -ErrorAction Stop
        if (-not $tpm) { $raisons += 'pas de puce TPM détectée (parfois activable dans le BIOS)' }
        elseif ($tpm.SpecVersion -notmatch '^2\.0') { $raisons += "TPM en version $(($tpm.SpecVersion -split ',')[0]) (2.0 requis)" }
    } catch { $raisons += 'puce TPM non détectée (parfois activable dans le BIOS)' }
    try {
        $sb = Confirm-SecureBootUEFI -ErrorAction Stop
        if (-not $sb) { $corrigeables += 'Secure Boot désactivé (à activer dans le BIOS)' }
    } catch { $raisons += 'démarrage en mode BIOS ancien (UEFI requis, conversion possible mais technique)' }
    if ($ramGo -lt 4) { $raisons += 'moins de 4 Go de mémoire' }
    $cpuOk = $null
    $nomCpu = $cpu.Name
    if ($nomCpu -match 'Core\(TM\) Ultra|Core Ultra|Ryzen AI') { $cpuOk = $true }
    elseif ($nomCpu -match 'i[3579]-(\d{4,5})') {
        $n = $Matches[1]
        if ($n.Length -eq 5 -or $n -match '^1[0-4]') { $gen = [int]$n.Substring(0, 2) } else { $gen = [int]$n.Substring(0, 1) }
        $cpuOk = ($gen -ge 8)
        if (-not $cpuOk) { $raisons += "processeur Intel de ${gen}e génération (8e minimum)" }
    }
    elseif ($nomCpu -match 'Ryzen.*?(\d{4})') {
        $serie = [int]$Matches[1].Substring(0, 1)
        if ($serie -ge 3) { $cpuOk = $true } elseif ($serie -le 1) { $cpuOk = $false; $raisons += 'processeur AMD Ryzen 1re génération (non supporté)' }
    }
    if ($raisons.Count -gt 0) { $verdict = 'non compatible (estimation)'; $etatC = 'alerte' }
    elseif ($cpuOk -eq $true) { $verdict = 'compatible (estimation)'; $etatC = 'ok' }
    else { $verdict = 'à vérifier (processeur non reconnu)'; $etatC = 'alerte' }
    $detailC = $verdict
    if ($raisons.Count -gt 0) { $detailC += ' : ' + ($raisons -join ', ') }
    if ($corrigeables.Count -gt 0) { $detailC += ' - à corriger : ' + ($corrigeables -join ', ') }
    D 'Windows' 'Compatible Windows 11 ?' $detailC $etatC
    if ($etatC -eq 'ok') { Reco 1 'Ce PC semble compatible Windows 11 : faire la mise à niveau gratuite (Windows Update ou l''Assistant d''installation de Microsoft), après une sauvegarde.' }
    elseif ($cpuOk -eq $null -and $raisons.Count -eq 0) { Reco 2 'Vérifier la compatibilité Windows 11 avec l''application « Contrôle d''intégrité du PC » (PC Health Check) de Microsoft.' }
} elseif ($build -lt 26200) {
    Reco 2 'Cette version de Windows 11 n''est probablement plus mise à jour : installer la dernière version via Windows Update.'
}

$attente = (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending') -or
           (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired')
if ($attente) { D 'Windows' 'Redémarrage en attente' 'oui (des mises à jour attendent un redémarrage)' 'alerte' }

if (-not $nettoyage) {
    Info 'Recherche des mises à jour Windows disponibles (jusqu''à 10 min)...'
    $rWU = Lancer-Job -Bloc $blocWU -Minutes 10 -Params @($false, $false)
    if ($rWU.Fini -and $rWU.Resultat -and -not $rWU.Resultat.Erreur) {
        $MajWindows = @($rWU.Resultat.Titres)
        $PilotesWU = @($rWU.Resultat.Pilotes)
        $FacultativesWU = @($rWU.Resultat.Facultatives)
        $etatWU = 'ok'; if ($MajWindows.Count -gt 0) { $etatWU = 'alerte' }
        D 'Windows' 'Mises à jour en attente' "$($MajWindows.Count)" $etatWU
        if ($MajWindows.Count -gt 0) {
            $txtMW = ($MajWindows | Select-Object -First 3) -join ' ; '
            if ($MajWindows.Count -gt 3) { $txtMW += " et $($MajWindows.Count - 3) autre(s)" }
            Reco 2 "$($MajWindows.Count) mise(s) à jour Windows à installer : $txtMW. Paramètres > Windows Update, ou lors d'un entretien complet."
        }
        if ($FacultativesWU.Count -gt 0) {
            D 'Windows' 'Mise(s) à jour facultative(s)' "$($FacultativesWU -join ' ; ') (non comptée(s) : à installer seulement si vous le souhaitez)" 'info'
        }
    } else { D 'Windows' 'Mises à jour en attente' 'recherche impossible ou trop longue' 'alerte' }
}
if ($uptime.TotalDays -gt 14) { Reco 3 'Redémarrer le PC au moins une fois par semaine (« Arrêter » ne suffit pas toujours à cause du démarrage rapide).' }

# =====================================================================
Etape 'DIAGNOSTIC - Pilotes et stabilité'
# =====================================================================
$secP = 'Pilotes et stabilité'
# Périphériques en erreur ou sans pilote (point d'exclamation jaune dans le Gestionnaire de périphériques)
$libellesErreur = @{ 1 = 'mal configuré'; 3 = 'pilote endommagé'; 10 = 'ne peut pas démarrer'; 18 = 'pilote à réinstaller';
    19 = 'configuration endommagée'; 28 = 'pilote absent'; 31 = 'ne fonctionne pas correctement'; 37 = 'pilote en échec';
    39 = 'pilote endommagé ou manquant'; 43 = 'arrêté après un problème'; 52 = 'pilote non signé' }
$PeripheriquesErreur = @(Get-CimInstance Win32_PnPEntity -ErrorAction SilentlyContinue |
    Where-Object { $_.ConfigManagerErrorCode -and @(0, 22, 24, 45) -notcontains [int]$_.ConfigManagerErrorCode } |
    ForEach-Object {
        $codeErr = [int]$_.ConfigManagerErrorCode
        $lib = $libellesErreur[$codeErr]; if (-not $lib) { $lib = "erreur $codeErr" }
        $nomP = $_.Name; if (-not $nomP) { $nomP = 'Périphérique inconnu' }
        [pscustomobject]@{ Nom = $nomP; Probleme = $lib }
    })
if ($PeripheriquesErreur.Count -gt 0) {
    $apercu = ($PeripheriquesErreur | Select-Object -First 3 | ForEach-Object { '{0} ({1})' -f $_.Nom, $_.Probleme }) -join ', '
    D $secP 'Périphériques en erreur' "$($PeripheriquesErreur.Count) : $apercu" 'alerte'
    Reco 2 ("Périphérique(s) sans pilote ou en erreur : {0}. Installer le pilote depuis le site du fabricant, ou via Windows Update > Options avancées > Mises à jour facultatives." -f (($PeripheriquesErreur | ForEach-Object { $_.Nom }) -join ', '))
} else { D $secP 'Périphériques en erreur' 'aucun' 'ok' }

# Pilote de la carte graphique
$gpus = @(Get-CimInstance Win32_VideoController -ErrorAction SilentlyContinue | Where-Object { $_.Name -notmatch 'Remote|Virtual|Parsec|Mirage|DisplayLink|Citrix' })
foreach ($g in $gpus) {
    if ($g.Name -match 'Microsoft Basic|Carte vidéo de base') {
        D $secP 'Carte graphique' "$($g.Name) : aucun vrai pilote graphique installé" 'grave'
        Reco 1 'Aucun pilote de carte graphique installé (pilote de base Microsoft) : installer celui du fabricant. En attendant, affichage lent et résolution limitée.'
        continue
    }
    $detailG = "$($g.Name) - pilote $($g.DriverVersion)"
    $etatG = 'ok'
    if ($g.DriverDate) {
        $dateP = [datetime]$g.DriverDate
        $detailG += " du $($dateP.ToString('dd/MM/yyyy'))"
        if (((Get-Date) - $dateP).Days -gt 365) {
            $etatG = 'alerte'
            $site = 'le site du fabricant'
            if ($g.Name -match 'NVIDIA|GeForce|Quadro') { $site = 'nvidia.com/drivers (ou l''application NVIDIA)' }
            elseif ($g.Name -match 'AMD|Radeon') { $site = 'amd.com/support (ou le logiciel AMD Adrenalin)' }
            elseif ($g.Name -match 'Intel') { $site = 'l''assistant Intel Driver & Support (intel.fr) ou le site du fabricant du PC' }
            Reco 3 "Le pilote de la carte graphique ($($g.Name)) a plus d'un an : le mettre à jour depuis $site."
        }
    }
    D $secP 'Carte graphique' $detailG $etatG
}

# Pilotes proposés par Windows Update (connu seulement en mode diagnostic, sinon traité au nettoyage)
if ($null -ne $PilotesWU) {
    $etatPW = 'ok'; if ($PilotesWU.Count -gt 0) { $etatPW = 'info' }
    D $secP 'Pilotes Windows Update' "$($PilotesWU.Count) proposé(s)" $etatPW
    if ($PilotesWU.Count -gt 0) { Reco 3 "$($PilotesWU.Count) pilote(s) proposé(s) par Windows Update (Paramètres > Windows Update > Options avancées > Mises à jour facultatives)." }
}

# Plantages des 30 derniers jours
$depuis = (Get-Date).AddDays(-30)
$ecransBleus   = @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-WER-SystemErrorReporting'; Id = 1001; StartTime = $depuis } -ErrorAction SilentlyContinue)
$arretsBrutaux = @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-Kernel-Power'; Id = 41; StartTime = $depuis } -ErrorAction SilentlyContinue)
# (n) Un écran bleu produit aussi un arrêt brutal (Kernel-Power 41) : on ne compte que les arrêts AU-DELÀ des écrans bleus.
# Les arrêts par appui long sur le bouton (PowerButtonTimestamp non nul) sont mis à part : habitude ou PC figé,
# on ne peut pas trancher, ils sont signalés sans alarmer. Champ illisible -> l'arrêt reste compté (prudence).
$auBouton = 0
foreach ($ev in $arretsBrutaux) {
    $pb = $null
    try {
        $dPb = @(([xml]$ev.ToXml()).Event.EventData.Data | Where-Object { $_.Name -eq 'PowerButtonTimestamp' })
        if ($dPb.Count -gt 0) { $pb = [string]$dPb[0].InnerText }
    } catch { }
    if ($pb -and $pb.Trim() -ne '' -and $pb.Trim() -ne '0') { $auBouton++ }
}
$arretsInexpliques = [math]::Max(0, $arretsBrutaux.Count - $auBouton - $ecransBleus.Count)
$etatPl = 'ok'
if ($auBouton -ge 3) { $etatPl = 'info' }
if ($ecransBleus.Count -gt 0 -or $arretsInexpliques -ge 3) { $etatPl = 'alerte' }
if ($ecransBleus.Count -ge 3) { $etatPl = 'grave' }
$nbEB = $ecransBleus.Count
if ($nbEB -eq 0) { $detailPl = 'aucun écran bleu' } elseif ($nbEB -eq 1) { $detailPl = '1 écran bleu' } else { $detailPl = "$nbEB écrans bleus" }
if ($arretsInexpliques -eq 0) { $detailPl += ', aucun arrêt brutal' }
elseif ($nbEB -gt 0) { if ($arretsInexpliques -eq 1) { $detailPl += ', 1 autre arrêt brutal' } else { $detailPl += ", $arretsInexpliques autres arrêts brutaux" } }
else { if ($arretsInexpliques -eq 1) { $detailPl += ', 1 arrêt brutal' } else { $detailPl += ", $arretsInexpliques arrêts brutaux" } }
if ($auBouton -eq 1) { $detailPl += ', 1 extinction au bouton' } elseif ($auBouton -gt 1) { $detailPl += ", $auBouton extinctions au bouton" }
if ($ecransBleus.Count -gt 0) {
    try { $codeBsod = [string]$ecransBleus[0].Properties[0].Value; if ($codeBsod) { $detailPl += " - dernier code : $(($codeBsod -split ' ')[0])" } } catch { }
}
D $secP 'Plantages (30 derniers jours)' $detailPl $etatPl
$conseilBsod = 'souvent un pilote (carte graphique en priorité) ou la mémoire. Mettre les pilotes à jour, puis tester la mémoire avec l''outil Windows « Diagnostic de mémoire » (taper mdsched dans Démarrer).'
if ($ecransBleus.Count -ge 3) { Reco 1 "$($ecransBleus.Count) écrans bleus en 30 jours : $conseilBsod" }
elseif ($ecransBleus.Count -gt 0) { Reco 2 "$($ecransBleus.Count) écran(s) bleu(s) en 30 jours : $conseilBsod" }
# Début de phrase (avant « : ») inchangé depuis la v3.0 : l'historique reconnaît la même recommandation
$debutArrets = "$arretsInexpliques arrêts brutaux en 30 jours (coupure de courant, surchauffe, alimentation fatiguée, ou PC éteint en maintenant le bouton)"
if ($arretsInexpliques -ge 10) {
    Reco 2 "$debutArrets : c'est fréquent. Vérifiez que les aérations ne sont pas encrassées de poussière ; si les arrêts continuent, faites contrôler l'alimentation électrique du PC."
} elseif ($arretsInexpliques -ge 3) {
    Reco 2 "$debutArrets : à surveiller."
} elseif ($auBouton -ge 3) {
    Reco 3 "$auBouton extinction(s) par appui long sur le bouton en 30 jours : sans gravité si c'est voulu. Si le PC ne répondait plus, c'est le signe d'un blocage à faire examiner."
}
$plantagesApp = @(Get-WinEvent -FilterHashtable @{ LogName = 'Application'; ProviderName = 'Application Error'; Id = 1000; StartTime = $depuis } -ErrorAction SilentlyContinue)
if ($plantagesApp.Count -gt 0) {
    $topApp = @($plantagesApp | Group-Object { [string]$_.Properties[0].Value } | Sort-Object Count -Descending | Select-Object -First 3)
    $etatApp = 'info'; if ($topApp[0].Count -ge 10) { $etatApp = 'alerte' }
    D $secP 'Programmes qui plantent' (($topApp | ForEach-Object { '{0} ({1} fois)' -f $_.Name, $_.Count }) -join ', ') $etatApp
    if ($topApp[0].Count -ge 10) { Reco 3 "$($topApp[0].Name) a planté $($topApp[0].Count) fois en 30 jours : le mettre à jour ou le réinstaller." }
} else { D $secP 'Programmes qui plantent' 'aucun' 'ok' }

# =====================================================================
Etape 'DIAGNOSTIC - Sécurité et sauvegarde'
# =====================================================================
$avTiers = @()
try {
    $avTiers = @(Get-CimInstance -Namespace 'root\SecurityCenter2' -ClassName AntiVirusProduct -ErrorAction Stop |
        Where-Object { $_.displayName -notmatch 'Windows Defender|Microsoft Defender' } | Select-Object -ExpandProperty displayName -Unique)
} catch { }
$defenderActif = $false
try {
    $mp = Get-MpComputerStatus -ErrorAction Stop
    $defenderActif = ($mp.AntivirusEnabled -and $mp.RealTimeProtectionEnabled)
} catch { }
if ($defenderActif) {
    $etatDef = 'ok'; if ($mp.AntivirusSignatureAge -gt 7) { $etatDef = 'alerte' }
    D 'Sécurité' 'Antivirus' "Microsoft Defender actif (définitions $(switch ([int]$mp.AntivirusSignatureAge) { 0 { 'du jour' } 1 { "d'hier" } default { "de $($mp.AntivirusSignatureAge) jours" } }))" $etatDef
} elseif ($avTiers.Count -gt 0) {
    D 'Sécurité' 'Antivirus' ($avTiers -join ', ') 'info'
    Reco 2 "Antivirus tiers installé ($($avTiers -join ', ')) : vérifier que la licence est valide. Sinon, le désinstaller : Microsoft Defender (gratuit et aussi efficace) reprend automatiquement le relais."
} else {
    D 'Sécurité' 'Antivirus' 'AUCUNE protection active détectée' 'grave'
    Reco 1 'Aucun antivirus actif : réactiver Microsoft Defender (Sécurité Windows > Protection contre les virus et menaces).'
}
if ($avTiers.Count -gt 1) { Reco 1 "Plusieurs antivirus installés en même temps ($($avTiers -join ', ')) : n'en garder qu'un seul." }

if ($blActif) {
    $detailBl = 'activé'
    if ($blCles.Count -gt 0) { $detailBl += " (identifiant de clé : $($blCles[0].KeyProtectorId))" }
    D 'Sécurité' 'Chiffrement BitLocker' $detailBl 'alerte'
    Reco 2 'Le disque est chiffré (BitLocker) : notez où trouver votre clé de récupération (https://account.microsoft.com/devices/recoverykey), sinon vous risquez de perdre vos données en cas de panne.'
} else {
    D 'Sécurité' 'Chiffrement BitLocker' 'non activé' 'info'
}

# Protections de Windows désactivées
try {
    $pfTiers = @(Get-CimInstance -Namespace 'root\SecurityCenter2' -ClassName FirewallProduct -ErrorAction SilentlyContinue | Select-Object -ExpandProperty displayName)
    $profilsOff = @(Get-NetFirewallProfile -ErrorAction Stop | Where-Object { -not $_.Enabled } | ForEach-Object {
        switch ([string]$_.Name) { 'Domain' { 'domaine' } 'Private' { 'privé' } 'Public' { 'public' } default { [string]$_.Name } } })
    if ($profilsOff.Count -eq 0) { D 'Sécurité' 'Pare-feu' 'activé' 'ok' }
    elseif ($pfTiers.Count -gt 0) { D 'Sécurité' 'Pare-feu' "géré par $($pfTiers -join ', ')" 'info' }
    else {
        D 'Sécurité' 'Pare-feu' "DÉSACTIVÉ (réseau $($profilsOff -join ', '))" 'grave'
        Reco 1 "Le pare-feu Windows est désactivé (réseau $($profilsOff -join ', ')) : le réactiver dans Sécurité Windows > Pare-feu et protection du réseau."
    }
} catch { }
$politiques = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System' -ErrorAction SilentlyContinue
if ($politiques -and $politiques.EnableLUA -eq 0) {
    D 'Sécurité' 'Contrôle de compte (UAC)' 'DÉSACTIVÉ' 'grave'
    Reco 1 'Le contrôle de compte d''utilisateur (UAC) est désactivé : n''importe quel programme peut modifier le système sans demander. Le réactiver (taper « UAC » dans Démarrer).'
} elseif ($politiques -and $politiques.ConsentPromptBehaviorAdmin -eq 0) {
    D 'Sécurité' 'Contrôle de compte (UAC)' 'réglé au minimum (ne demande jamais)' 'alerte'
    Reco 2 'Le contrôle de compte d''utilisateur (UAC) est réglé au minimum : le remonter au niveau par défaut (taper « UAC » dans Démarrer).'
} else { D 'Sécurité' 'Contrôle de compte (UAC)' 'activé' 'ok' }
$ssExplorer  = (Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer' -ErrorAction SilentlyContinue).SmartScreenEnabled
$ssPolitique = (Get-ItemProperty 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\System' -ErrorAction SilentlyContinue).EnableSmartScreen
if ($ssExplorer -eq 'Off' -or $ssPolitique -eq 0) {
    D 'Sécurité' 'Filtre SmartScreen' 'désactivé' 'alerte'
    Reco 2 'Le filtre SmartScreen est désactivé : le réactiver (Sécurité Windows > Contrôle des applications et du navigateur). Il bloque les fichiers et sites dangereux connus.'
} else { D 'Sécurité' 'Filtre SmartScreen' 'activé' 'ok' }
$rdp = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server' -ErrorAction SilentlyContinue).fDenyTSConnections
if ($rdp -eq 0) {
    D 'Sécurité' 'Bureau à distance' 'activé' 'alerte'
    Reco 2 'Le Bureau à distance est activé : le désactiver s''il ne sert pas (Paramètres > Système > Bureau à distance). C''est une porte d''entrée fréquente pour les pirates.'
} else { D 'Sécurité' 'Bureau à distance' 'désactivé' 'ok' }
$invite = Get-LocalUser -ErrorAction SilentlyContinue | Where-Object { $_.SID.Value -like '*-501' }
if ($invite -and $invite.Enabled) {
    D 'Sécurité' 'Compte Invité' 'activé' 'alerte'
    Reco 2 'Le compte Invité est activé : le désactiver.'
}

# Sauvegarde
$sauvegardes = @()
$docs = [Environment]::GetFolderPath('MyDocuments')
$bureauUtil = [Environment]::GetFolderPath('Desktop')
if ($docs -match 'OneDrive' -or $bureauUtil -match 'OneDrive') { $sauvegardes += 'OneDrive (Documents/Bureau synchronisés)' }
elseif (Test-Path 'HKCU:\Software\Microsoft\OneDrive\Accounts\*') {
    $odComptes = @(Get-ChildItem 'HKCU:\Software\Microsoft\OneDrive\Accounts' -ErrorAction SilentlyContinue | Where-Object { (Get-ItemProperty $_.PSPath -ErrorAction SilentlyContinue).UserFolder })
    if ($odComptes.Count -gt 0) { $sauvegardes += 'OneDrive (connecté, mais Documents/Bureau non synchronisés)' }
}
if (Test-Path "$env:LOCALAPPDATA\Microsoft\Windows\FileHistory\Configuration\Config1.xml") { $sauvegardes += 'Historique des fichiers' }
$clesLogiciels = @(
    'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
    'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*',
    'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*'
)
$logiciels = @(Get-ItemProperty $clesLogiciels -ErrorAction SilentlyContinue |
    Where-Object { $_.DisplayName } | Select-Object -ExpandProperty DisplayName -Unique | Sort-Object)
$motifsSauvegarde = 'Acronis|Macrium|Veeam|Backblaze|Google Drive|Dropbox|IDrive|pCloud|Synology|Cobian|Carbonite|EaseUS Todo|AOMEI Backupper|Paragon Backup|Duplicati|Kdrive|Nextcloud'
$sauvegardes += @($logiciels | Where-Object { $_ -match $motifsSauvegarde })
if ($sauvegardes.Count -gt 0) {
    D 'Sécurité' 'Sauvegarde' ($sauvegardes -join ', ') 'ok'
    if ($sauvegardes -match 'non synchronisés' -and $sauvegardes.Count -eq 1) {
        Reco 2 'OneDrive est installé mais Documents et Bureau ne sont pas sauvegardés : activer la sauvegarde des dossiers dans OneDrive.'
    }
} else {
    D 'Sécurité' 'Sauvegarde' 'aucune sauvegarde détectée' 'grave'
    Reco 1 'Aucune sauvegarde détectée : mettre en place une sauvegarde (disque externe avec l''Historique des fichiers, ou OneDrive / autre service en ligne). C''est la seule protection contre les pannes et les rançongiciels.'
}

# =====================================================================
Etape 'DIAGNOSTIC - Logiciels et démarrage'
# =====================================================================
$motifsIndesirables = 'CCleaner|IObit|Driver Booster|Advanced SystemCare|Smart Defrag|Reimage|Restoro|PC Cleaner|PC Optimizer|Driver Easy|DriverPack|Driver Support|Avast Cleanup|AVG TuneUp|Segurazo|ByteFence|WebCompanion|Wajam|Toolbar|OneSafe|Wise Care|Glary|Auslogics|SlimCleaner|Outbyte|Fortect|PC Accelerate|Systweak|Advanced Driver Updater|Driver Reviver|MyPC Utilities|Shield Antivirus|PC HelpSoft'
$Indesirables = @($logiciels | Where-Object { $_ -match $motifsIndesirables })
if ($Indesirables.Count -gt 0) {
    D 'Logiciels' 'Logiciels inutiles/douteux' "$($Indesirables.Count) trouvé(s)" 'alerte'
    Reco 2 "Désinstaller ces logiciels inutiles ou douteux : $($Indesirables -join ', ')."
} else { D 'Logiciels' 'Logiciels inutiles/douteux' 'aucun connu détecté' 'ok' }
D 'Logiciels' 'Logiciels installés' "$($logiciels.Count)"

# En mode 3 la liste a déjà été lue pour les questions ; sinon (modes 1 et 2) on la lit ici
if ($winget -and -not $wingetLu) {
    Info 'Recherche des mises à jour de logiciels...'
    $MajLogiciels = @(Winget-ListeMaj)
}
if ($winget) {
    $idsChoisis = @($majChoisies | ForEach-Object { $_.Id })
    $MajRestantes = @($MajLogiciels | Where-Object { $idsChoisis -notcontains $_.Id })
    if ($MajLogiciels.Count -eq 0) { D 'Logiciels' 'Mises à jour de logiciels' 'tout est à jour' 'ok' }
    else {
        $nomsML = @($MajLogiciels | ForEach-Object { $_.Nom })
        $txtML = "$($MajLogiciels.Count) disponible(s) : $(($nomsML | Select-Object -First 5) -join ', ')"
        if ($nomsML.Count -gt 5) { $txtML += ' (liste complète en fin de rapport)' }
        if ($majChoisies.Count -gt 0) { $txtML += " - $($majChoisies.Count) sélectionnée(s) pour l'entretien" }
        D 'Logiciels' 'Mises à jour de logiciels' $txtML 'info'
    }
    if ($MajRestantes.Count -gt 0) {
        $detML = @($MajRestantes | Select-Object -First 5 | ForEach-Object { "$($_.Nom) ($(Texte-Versions $_))" })
        $txtR = $detML -join ', '; if ($MajRestantes.Count -gt 5) { $txtR += " et $($MajRestantes.Count - 5) autre(s)" }
        $txtOu = " Le plus simple : lancez un entretien complet et choisissez-les dans la liste proposée. Sinon, depuis le site de leur éditeur."
        if ($nettoyage -and -not $express) { $txtOu = " Vous pourrez les choisir lors d'un prochain entretien complet, ou les mettre à jour depuis le site de leur éditeur." }
        Reco 3 "Logiciel(s) à mettre à jour : $txtR.$txtOu"
    }
} else { D 'Logiciels' 'Mises à jour de logiciels' 'winget absent (installer « Programme d''installation d''application » depuis le Microsoft Store)' 'info' }

# Programmes au démarrage : registre, dossiers Démarrage, tâches planifiées
function Extraire-Executable([string]$commande) {
    if (-not $commande) { return $null }
    $c = [Environment]::ExpandEnvironmentVariables($commande).Trim()
    # rundll32 : l'éditeur utile est celui de la DLL lancée, pas celui de Windows
    if ($c -match '^"?(?:[^"]*\\)?rundll32(?:\.exe)?"?\s+"?([^",]+\.dll)') { return $Matches[1] }
    if ($c -match '^"([^"]+)"') { return $Matches[1] }
    $c = $c.Trim('"', ' ')
    if (-not $c) { return $null }
    if ($c -match '^(.+?\.(exe|com|bat|cmd|vbs|js|ps1|scr))(\s|$)') { return $Matches[1] }
    return ($c -split '\s')[0]
}
function Etat-Demarrage([string]$ruche, [string]$sousCle, [string]$nom) {
    $chemin = "$ruche\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\$sousCle"
    # Sans -Name : une valeur absente ne doit pas produire d'erreur (même interceptée, elle s'écrit dans le journal)
    $p = Get-ItemProperty -Path $chemin -ErrorAction SilentlyContinue
    if ($p -and $p.PSObject.Properties[$nom]) {
        $v = $p.$nom
        if ($v -and ($v[0] % 2) -eq 1) { return 'désactivé' }
    }
    return 'actif'
}
$sourcesRun = @(
    @{ Cle = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'; Ruche = 'HKCU:'; Sous = 'Run'; Lib = 'Utilisateur' },
    @{ Cle = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run'; Ruche = 'HKLM:'; Sous = 'Run'; Lib = 'Tous les utilisateurs' },
    @{ Cle = 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Run'; Ruche = 'HKLM:'; Sous = 'Run32'; Lib = 'Tous les utilisateurs' }
)
foreach ($s in $sourcesRun) {
    $cle = Get-Item $s.Cle -ErrorAction SilentlyContinue
    if ($cle) {
        foreach ($n in $cle.GetValueNames()) {
            if ($n) { $Demarrage.Add([pscustomobject]@{ Nom = $n; Source = $s.Lib; Etat = (Etat-Demarrage $s.Ruche $s.Sous $n); Chemin = (Extraire-Executable ([string]$cle.GetValue($n))); Editeur = '' }) }
        }
    }
}
foreach ($f in @(@{ Dossier = [Environment]::GetFolderPath('Startup'); Ruche = 'HKCU:' }, @{ Dossier = [Environment]::GetFolderPath('CommonStartup'); Ruche = 'HKLM:' })) {
    if ($f.Dossier -and (Test-Path $f.Dossier)) {
        Get-ChildItem $f.Dossier -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -ne 'desktop.ini' } | ForEach-Object {
            $cible = $_.FullName
            if ($_.Extension -eq '.lnk') { try { $cible = (New-Object -ComObject WScript.Shell).CreateShortcut($_.FullName).TargetPath } catch { } }
            $Demarrage.Add([pscustomobject]@{ Nom = $_.BaseName; Source = 'Dossier Démarrage'; Etat = (Etat-Demarrage $f.Ruche 'StartupFolder' $_.Name); Chemin = $cible; Editeur = '' })
        }
    }
}
Get-ScheduledTask -ErrorAction SilentlyContinue | Where-Object {
    $_.TaskPath -notlike '\Microsoft\*' -and $_.State -ne 'Disabled' -and
    ($_.Triggers | Where-Object { $_.CimClass.CimClassName -match 'Logon|Boot' })
} | ForEach-Object {
    $act = $_.Actions | Where-Object { $_.Execute } | Select-Object -First 1
    $Demarrage.Add([pscustomobject]@{ Nom = $_.TaskName; Source = 'Tâche planifiée'; Etat = 'actif'; Chemin = (Extraire-Executable ([string]$act.Execute)); Editeur = '' })
}

# Noms lisibles (sans identifiants techniques)
foreach ($e in $Demarrage) {
    $e.Nom = ($e.Nom -replace '\{[0-9A-Fa-f\-]{36}\}', '' -replace '-S-1-5-[\d\-]+$', '' -replace '_[0-9A-Fa-f]{32}$', '').Trim()
}

# Éditeur (signature numérique) de chaque programme lancé au démarrage
$lanceurs = '\\(powershell|pwsh|wscript|cscript|mshta|cmd)\.exe$'
foreach ($e in $Demarrage) {
    if (-not $e.Chemin) { $e.Editeur = 'fichier introuvable'; continue }
    # Caractères interdits (commande mal formée) : Test-Path afficherait une erreur rouge
    if ($e.Chemin.IndexOfAny([IO.Path]::GetInvalidPathChars()) -ge 0 -or $e.Chemin.Contains('"')) { $e.Editeur = 'fichier introuvable'; continue }
    if (-not (Test-Path -LiteralPath $e.Chemin -ErrorAction SilentlyContinue)) {
        $sys = Join-Path "$env:SystemRoot\System32" $e.Chemin
        if (Test-Path -LiteralPath $sys -ErrorAction SilentlyContinue) { $e.Chemin = $sys } else { $e.Editeur = 'fichier introuvable'; continue }
    }
    if ($e.Chemin -match $lanceurs) { $e.Editeur = 'lance un script'; continue }
    try {
        $sig = Get-AuthenticodeSignature -LiteralPath $e.Chemin -ErrorAction Stop
        if ($sig.Status -eq 'Valid') { $e.Editeur = $sig.SignerCertificate.GetNameInfo([Security.Cryptography.X509Certificates.X509NameType]::SimpleName, $false) }
        else { $e.Editeur = 'NON SIGNÉ' }
        # Pilote signé par Microsoft pour le compte d'un fabricant : afficher le vrai fabricant
        if ($e.Editeur -match 'Hardware Compatibility Publisher') {
            $societe = (Get-Item -LiteralPath $e.Chemin -ErrorAction SilentlyContinue).VersionInfo.CompanyName
            if ($societe -and $societe.Trim()) { $e.Editeur = "$($societe.Trim()) (certifié par Microsoft)" }
        }
    } catch { $e.Editeur = 'inconnu' }
}
# Classement des programmes actifs (seulement s'ils sont signés : un nom seul peut être imité)
#  - « à garder » : composants de Windows, de sécurité, de mise à jour ou de pilotes
#  - « facultatif » : logiciel d'un éditeur connu, sans danger, utile seulement si vous vous en servez souvent
$aGarder = '^(SecurityHealth|Windows Defender|OneDrive|MicrosoftEdgeUpdate|RtkAudUService|RTHDVCPL|Realtek|WavesSvc|SynTPEnh|ETDCtrl|IAStorIcon|SunJavaUpdateSched|Intel.*Graphics|igfx|NvBackend|NVIDIA Display|AMD External Events|Synaptics|Elan)'
$editeursConnus = '^(Microsoft|Valve|Discord|Spotify|Logitech|Logi |SteelSeries|GN Hearing|NVIDIA|Intel|Advanced Micro Devices|AMD|Realtek|Synaptics|ELAN|Cloudflare|Focusrite|Oracle|Google|Apple|Adobe|Dropbox|Zoom|Slack|Mozilla|Opera|Brave|Corsair|Razer|ASUSTeK|ASUS|Micro-Star|MSI|Lenovo|HP Inc|Hewlett|Dell|Acer|Samsung|Epic Games|Ubisoft|Electronic Arts|Riot Games|Blizzard|Bitdefender|ESET|Kaspersky|Malwarebytes|Gen Digital|NortonLifeLock|Avast|AVG|Proton|Nord Security|NordVPN|Brother|Canon|Seiko Epson|Epson|HP|Western Digital|Seagate|Creative|Elgato|Wacom|Plantronics|Jabra|Sonos|Bose|Garmin|WhatsApp|Meta|Telegram|Docker|Kingston|Philips|Rockstar|Tencent)\b'
$signesNon = @('', 'NON SIGNÉ', 'lance un script', 'fichier introuvable', 'inconnu')
foreach ($e in $Demarrage) {
    if ($e.Etat -ne 'actif' -or $signesNon -contains [string]$e.Editeur) { continue }
    if ($e.Nom -match $aGarder) { $e.Etat = 'à garder' }
    elseif ([string]$e.Editeur -match $editeursConnus) { $e.Etat = 'facultatif' }
}
$suspects = @($Demarrage | Where-Object { $_.Etat -eq 'actif' -and ($_.Editeur -eq 'NON SIGNÉ' -or $_.Editeur -eq 'lance un script') })
$dansTemp = @($suspects | Where-Object { $_.Chemin -match '\\AppData\\Local\\Temp\\|\\Windows\\Temp\\|\\Users\\Public\\' })
$introuvables = @($Demarrage | Where-Object { $_.Etat -ne 'désactivé' -and $_.Editeur -eq 'fichier introuvable' })
if ($dansTemp.Count -gt 0) {
    Reco 1 "Programme(s) lancé(s) au démarrage depuis un dossier temporaire ou public : $(($dansTemp | ForEach-Object { $_.Nom }) -join ', '). C'est typique d'un logiciel malveillant : lancer une analyse antivirus complète."
}
if ($suspects.Count -gt 0) {
    D 'Logiciels' 'Démarrage sans éditeur vérifié' "$($suspects.Count) : $(($suspects | ForEach-Object { $_.Nom }) -join ', ')" 'alerte'
    Reco 2 "Programme(s) au démarrage sans éditeur vérifié : $(($suspects | ForEach-Object { $_.Nom }) -join ', '). Pas forcément dangereux (petits logiciels gratuits), mais à examiner : chercher le nom sur internet et le désactiver en cas de doute."
} else { D 'Logiciels' 'Démarrage sans éditeur vérifié' 'aucun' 'ok' }
if ($introuvables.Count -gt 0) {
    Reco 3 "Entrée(s) de démarrage vers un programme supprimé : $(($introuvables | ForEach-Object { $_.Nom }) -join ', '). Sans danger, peut être désactivée."
}

$actifs = @($Demarrage | Where-Object { $_.Etat -eq 'actif' -or $_.Etat -eq 'facultatif' })
$etatDem = 'ok'; if ($actifs.Count -gt 12) { $etatDem = 'alerte' }
$nbGarder = @($Demarrage | Where-Object { $_.Etat -eq 'à garder' }).Count
$nbFacultatif = @($Demarrage | Where-Object { $_.Etat -eq 'facultatif' }).Count
$nbAutres = $actifs.Count - $nbFacultatif
$nbDesactives = @($Demarrage | Where-Object { $_.Etat -eq 'désactivé' }).Count
$morceauxDem = @("$nbGarder à garder")
if ($nbFacultatif -gt 0) { $morceauxDem += "$nbFacultatif facultatif(s)" }
if ($nbAutres -gt 0) { $morceauxDem += "$nbAutres autre(s)" }
$morceauxDem += "$nbDesactives désactivé(s)"
D 'Logiciels' 'Programmes au démarrage' ($morceauxDem -join ', ') $etatDem
if ($actifs.Count -gt 12) { Reco 2 "$($actifs.Count) programmes se lancent au démarrage : désactiver les inutiles (Gestionnaire des tâches > Applications de démarrage)." }

# ---------- Conseils matériel ----------
if ($systemeSurHDD) {
    Reco 1 'Windows est installé sur un disque dur classique : le remplacer par un SSD est l''amélioration la plus efficace (PC plusieurs fois plus réactif, pour quelques dizaines d''euros).'
}
if ($ramGo -lt 8) {
    $libre = ($emplacements -and $barrettes.Count -lt $emplacements)
    if ($libre) { Reco 2 "Seulement $ramGo Go de mémoire, avec un emplacement libre : ajouter une barrette pour atteindre 8 à 16 Go." }
    else { Reco 2 "Seulement $ramGo Go de mémoire : passer à 8 Go minimum si possible (sur certains portables, la mémoire est soudée et non extensible)." }
}
if ($anneeBios -and ((Get-Date).Year - $anneeBios) -ge 8) {
    Reco 3 'PC de 8 ans ou plus : s''il reste lent après l''entretien (et un SSD), envisager son remplacement.'
}

# =====================================================================
#  NETTOYAGE
# =====================================================================
$redemarrageNecessaire = $attente
if ($nettoyage) {

    Etape 'ENTRETIEN 1/9 - Point de restauration'
    $cleRestore = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\SystemRestore'
    try {
        Enable-ComputerRestore -Drive "$env:SystemDrive\" -ErrorAction Stop
        New-ItemProperty -Path $cleRestore -Name SystemRestorePointCreationFrequency -Value 0 -PropertyType DWord -Force | Out-Null
        Checkpoint-Computer -Description "Avant $NomOutil $horodatage" -RestorePointType MODIFY_SETTINGS -ErrorAction Stop
        Action 'Point de restauration' 'ok' 'créé (pour revenir en arrière : taper rstrui)'
    } catch {
        Action 'Point de restauration' 'echec' $_.Exception.Message
        if (-not (Demander 'Continuer quand même sans filet de sécurité ?')) {
            $nettoyage = $false
        }
    } finally {
        Remove-ItemProperty -Path $cleRestore -Name SystemRestorePointCreationFrequency -ErrorAction SilentlyContinue
    }
}

if ($nettoyage) {
    Etape 'ENTRETIEN 2/9 - Antivirus'
    if ($defenderActif) {
        $r = Lancer-Job -Bloc { Update-MpSignature -ErrorAction Stop } -Minutes 15
        if ($r.Fini -and $r.Erreur -match '0x80070652') {
            # 0x80070652 : une autre installation est en cours (souvent Windows Update) -> nouvel essai dans 1 min
            Info 'Une autre installation Windows est en cours, nouvel essai dans 1 min...'
            Start-Sleep -Seconds 60
            $r = Lancer-Job -Bloc { Update-MpSignature -ErrorAction Stop } -Minutes 15
        }
        if ($r.Fini -and -not $r.Erreur) { Action 'Définitions antivirus' 'ok' 'à jour' }
        elseif ($r.Erreur -match '0x80070652') { Action 'Définitions antivirus' 'alerte' 'mise à jour impossible pour l''instant (une autre installation Windows est en cours) : Windows la refera automatiquement. Analyse faite avec les définitions actuelles.' }
        elseif (-not $r.Fini) { Action 'Définitions antivirus' 'alerte' "$($r.Erreur). Analyse faite avec les définitions actuelles." }
        else { Action 'Définitions antivirus' 'alerte' "mise à jour impossible ($($r.Erreur)). Windows réessaiera seul ; sinon : Sécurité Windows > Protection contre les virus et menaces > Mises à jour. Analyse faite avec les définitions actuelles." }

        Info 'Analyse rapide en cours (5 à 15 min)...'
        $debutScan = Get-Date
        $r = Lancer-Job -Bloc { Start-MpScan -ScanType QuickScan -ErrorAction Stop } -Minutes 40
        $menaces = @(Get-MpThreatDetection -ErrorAction SilentlyContinue | Where-Object { $_.InitialDetectionTime -ge $debutScan })
        if (-not $r.Fini -or $r.Erreur) { Action 'Analyse rapide' 'alerte' "$($r.Erreur)" }
        elseif ($menaces.Count -gt 0) {
            Action 'Analyse rapide' 'alerte' "$($menaces.Count) menace(s) détectée(s) et traitée(s)"
            Reco 1 'Des menaces ont été détectées : vérifier dans Sécurité Windows > Historique de protection, et changer les mots de passe importants par précaution.'
        } else { Action 'Analyse rapide' 'ok' 'aucune menace' }
    } else { Action 'Antivirus' 'ignore' 'Defender inactif (antivirus tiers), analyse non lancée' }

    Etape 'ENTRETIEN 3/9 - Fichiers inutiles'
    foreach ($t in $dossiersTemp) { $null = Parcourir-SansLien $t $true }
    Action 'Fichiers temporaires' 'ok' 'supprimés (ceux en cours d''utilisation sont ignorés, les liens vers d''autres dossiers ne sont jamais suivis)'

    Info 'Nettoyage de disque Windows en cours...'
    $cleCaches = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\VolumeCaches'
    $exclus = @('DownloadsFolder', 'Recycle Bin', 'Previous Installations')
    Get-ChildItem $cleCaches -ErrorAction SilentlyContinue | ForEach-Object {
        if ($exclus -notcontains $_.PSChildName) {
            New-ItemProperty -Path $_.PSPath -Name StateFlags0099 -Value 2 -PropertyType DWord -Force -ErrorAction SilentlyContinue | Out-Null
        }
    }
    $r = Lancer-Exe -Exe "$env:SystemRoot\System32\cleanmgr.exe" -Arguments '/sagerun:99' -Minutes 30
    Get-ChildItem $cleCaches -ErrorAction SilentlyContinue | ForEach-Object {
        Remove-ItemProperty -Path $_.PSPath -Name StateFlags0099 -ErrorAction SilentlyContinue
    }
    if ($r.Fini) { Action 'Nettoyage de disque' 'ok' 'terminé (votre dossier Téléchargements n''est jamais touché)' }
    else { Action 'Nettoyage de disque' 'alerte' "$($r.Erreur)" }

    if ($qCorbeille) {
        Clear-RecycleBin -Force -ErrorAction SilentlyContinue
        Action 'Corbeille' 'ok' 'vidée (à votre demande)'
    } else { Action 'Corbeille' 'ignore' 'conservée (vous avez choisi de ne pas la vider)' }
    ipconfig /flushdns | Out-Null

    Etape 'ENTRETIEN 4/9 - Réparation de Windows'
    if ($express) { Info 'Non incluse en mode express.' } else {
    Info 'DISM RestoreHealth en cours (10 à 30 min, besoin d''internet)...'
    $r = Lancer-Exe -Exe "$env:SystemRoot\System32\Dism.exe" -Arguments '/Online /Cleanup-Image /RestoreHealth' -Minutes 60
    if (-not $r.Fini) { Action 'Réparation image Windows (DISM)' 'alerte' $r.Erreur }
    elseif ($r.Code -eq 0 -or $r.Code -eq 3010) { Action 'Réparation image Windows (DISM)' 'ok' 'image saine ou réparée' }
    else { Action 'Réparation image Windows (DISM)' 'echec' "code $($r.Code) : vérifier la connexion internet et relancer à la main" }

    # SFC se bloque si Windows attend un redémarrage ou si une autre opération de maintenance tourne
    $attenteSfc = (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending') -or
                  (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired')
    if (-not $attenteSfc -and (Get-Process TiWorker -ErrorAction SilentlyContinue)) {
        Info 'Une maintenance Windows est déjà en cours, attente de sa fin (10 min maximum)...'
        $finAttente = (Get-Date).AddMinutes(10)
        while ((Get-Process TiWorker -ErrorAction SilentlyContinue) -and (Get-Date) -lt $finAttente) { Start-Sleep -Seconds 15 }
        if (Get-Process TiWorker -ErrorAction SilentlyContinue) { $attenteSfc = $true }
    }
    if ($attenteSfc) {
        $r = $null
        $redemarrageNecessaire = $true
        Action 'Fichiers système (SFC)' 'ignore' 'reporté : Windows attend un redémarrage ou une maintenance est en cours (SFC se bloquerait)'
        Reco 2 'Après redémarrage, lancer « sfc /scannow » dans un terminal administrateur (vérification des fichiers système reportée).'
    } else {
        Info 'Vérification des fichiers système (SFC, 10 à 20 min)...'
        $r = Lancer-Exe -Exe "$env:SystemRoot\System32\sfc.exe" -Arguments '/scannow' -Minutes 45 -Capture
    }
    if ($null -eq $r) { }
    elseif (-not $r.Fini) { Action 'Fichiers système (SFC)' 'alerte' $r.Erreur }
    elseif ($r.Sortie -match 'aucune violation|did not find any integrity') { Action 'Fichiers système (SFC)' 'ok' 'aucun fichier endommagé' }
    elseif ($r.Sortie -match 'les a réparés|successfully repaired') { Action 'Fichiers système (SFC)' 'ok' 'fichiers endommagés réparés' }
    elseif ($r.Sortie -match "n'a pas pu|unable to fix") {
        Action 'Fichiers système (SFC)' 'alerte' 'certains fichiers n''ont pas pu être réparés'
        Reco 2 'SFC n''a pas pu réparer certains fichiers système : redémarrer puis relancer « sfc /scannow » en administrateur.'
    } else {
        $fin = ($r.Sortie -split "`n" | Where-Object { $_.Trim() } | Select-Object -Last 1)
        Action 'Fichiers système (SFC)' 'alerte' "résultat non reconnu : $fin"
    }

    Info 'Vérification du disque (chkdsk)...'
    $r = Lancer-Exe -Exe "$env:SystemRoot\System32\chkdsk.exe" -Arguments "$($env:SystemDrive) /scan" -Minutes 30 -Capture
    if (-not $r.Fini) { Action 'Vérification du disque' 'alerte' $r.Erreur }
    elseif ($r.Code -le 2) { Action 'Vérification du disque' 'ok' 'aucune erreur' }
    else {
        fsutil dirty set $env:SystemDrive | Out-Null
        $redemarrageNecessaire = $true
        Action 'Vérification du disque' 'alerte' 'erreurs trouvées : réparation programmée au prochain redémarrage'
        Reco 1 'Des erreurs ont été trouvées sur le disque : une réparation se lancera au prochain redémarrage (peut être longue, ne pas éteindre). Faire une sauvegarde rapidement.'
    }

    }

    Etape 'ENTRETIEN 5/9 - Mises à jour Windows'
    if ($qWU) {
        Info 'Recherche, téléchargement et installation (peut être long, sans affichage de progression)...'
        $r = Lancer-Job -Bloc $blocWU -Minutes 120 -Params @($true, [bool]$qPilotes)
        if (-not $r.Fini) { Action 'Mises à jour Windows' 'alerte' "$($r.Erreur) : terminer via Paramètres > Windows Update" }
        elseif (-not $r.Resultat -or $r.Resultat.Erreur) { Action 'Mises à jour Windows' 'echec' "$($r.Resultat.Erreur) $($r.Erreur) : passer par Paramètres > Windows Update" }
        else {
            $MajWindows = @($r.Resultat.Titres)
            $PilotesWU = @($r.Resultat.Pilotes)
            $FacultativesWU = @($r.Resultat.Facultatives)
            if ($FacultativesWU.Count -gt 0) {
                D 'Windows' 'Mise(s) à jour facultative(s)' "$($FacultativesWU -join ' ; ') (non installée(s) : à faire seulement si vous le souhaitez, depuis Paramètres > Windows Update)" 'info'
            }
            $nbPilotesInst = 0; if ($qPilotes) { $nbPilotesInst = $PilotesWU.Count; $MajWindows += $PilotesWU }
            foreach ($t in $MajWindows) { Info " - $t" }
            if ($MajWindows.Count -eq 0) { Action 'Mises à jour Windows' 'ok' 'Windows était déjà à jour' }
            else {
                $detailMaj = "$($MajWindows.Count - $nbPilotesInst) mise(s) à jour installée(s)"
                if ($nbPilotesInst -gt 0) { $detailMaj += " dont $nbPilotesInst pilote(s)" ; $detailMaj = "$($MajWindows.Count) mise(s) à jour installée(s), dont $nbPilotesInst pilote(s)" }
                switch ($r.Resultat.Code) {
                    2 { Action 'Mises à jour Windows' 'ok' $detailMaj }
                    3 { Action 'Mises à jour Windows' 'alerte' 'installées en partie : relancer Windows Update après redémarrage' }
                    default { Action 'Mises à jour Windows' 'echec' "code $($r.Resultat.Code) : passer par Paramètres > Windows Update" }
                }
            }
            if ($r.Resultat.Reboot) { $redemarrageNecessaire = $true }
        }
    } elseif ($express) { Info 'Non incluses en mode express.' }
    else { Action 'Mises à jour Windows' 'ignore' 'non demandé' }

    Etape 'ENTRETIEN 6/9 - Mises à jour des logiciels'
    if ($majChoisies.Count -gt 0) {
        $reussies = @(); $ratees = @()
        foreach ($m in $majChoisies) {
            Info "Mise à jour de $($m.Nom)..."
            $r = Lancer-Exe -Exe $winget -Arguments "upgrade --id `"$($m.Id)`" --exact --silent --accept-source-agreements --accept-package-agreements" -Minutes 20
            if ($r.Fini -and $r.Code -eq 0) { $reussies += $m.Nom }
            else { $ratees += $m.Nom; Info "  échec (code $($r.Code) $($r.Erreur))" }
        }
        if ($ratees.Count -eq 0) { Action 'Mises à jour des logiciels' 'ok' "$($reussies.Count) logiciel(s) mis à jour" }
        else {
            Action 'Mises à jour des logiciels' 'alerte' "$($reussies.Count) réussie(s), échec pour : $($ratees -join ', ')"
            Reco 3 "Mise à jour automatique impossible pour : $($ratees -join ', '). Souvent parce que le logiciel est ouvert ou que son installeur refuse le mode automatique : fermez-le puis relancez un entretien complet, ou mettez-le à jour depuis le site de son éditeur."
        }
    } elseif ($express) { Info 'Non incluses en mode express (voir la liste en fin de rapport).' }
    else { Action 'Mises à jour des logiciels' 'ignore' 'aucune sélectionnée' }

    Etape 'ENTRETIEN 7/9 - Nettoyage des anciennes mises à jour'
    if ($express) { Info 'Non inclus en mode express.' } else {
    Info 'En cours (10 à 20 min)...'
    $r = Lancer-Exe -Exe "$env:SystemRoot\System32\Dism.exe" -Arguments '/Online /Cleanup-Image /StartComponentCleanup' -Minutes 60
    if ($r.Fini -and ($r.Code -eq 0 -or $r.Code -eq 3010)) { Action 'Anciennes mises à jour' 'ok' 'nettoyées' }
    elseif (-not $r.Fini) { Action 'Anciennes mises à jour' 'alerte' $r.Erreur }
    else { Action 'Anciennes mises à jour' 'alerte' "code $($r.Code) (sans gravité, souvent une mise à jour en attente de redémarrage)" }
    }

    Etape 'ENTRETIEN 8/9 - Optimisation du disque'
    $r = Lancer-Job -Bloc { param($l) Optimize-Volume -DriveLetter $l -ErrorAction Stop } -Minutes 60 -Params @($lettre)
    if ($r.Fini -and -not $r.Erreur) { Action 'Optimisation du disque' 'ok' 'TRIM (SSD) ou défragmentation (disque dur) effectué' }
    else { Action 'Optimisation du disque' 'alerte' "$($r.Erreur)" }

    Etape 'ENTRETIEN 9/9 - Analyse antivirus complète'
    if ($qComplete -and $defenderActif) {
        Info 'Analyse complète en cours (30 min à 3 h)...'
        $debutScan = Get-Date
        $r = Lancer-Job -Bloc { Start-MpScan -ScanType FullScan -ErrorAction Stop } -Minutes 300
        $menaces = @(Get-MpThreatDetection -ErrorAction SilentlyContinue | Where-Object { $_.InitialDetectionTime -ge $debutScan })
        if (-not $r.Fini -or $r.Erreur) { Action 'Analyse complète' 'alerte' "$($r.Erreur)" }
        elseif ($menaces.Count -gt 0) {
            Action 'Analyse complète' 'alerte' "$($menaces.Count) menace(s) détectée(s) et traitée(s)"
            Reco 1 'Des menaces ont été détectées lors de l''analyse complète : vérifier dans Sécurité Windows > Historique de protection.'
        } else { Action 'Analyse complète' 'ok' 'aucune menace' }
    } elseif ($express) { Info 'Non incluse en mode express.' }
    else { Action 'Analyse complète' 'ignore' 'non demandée' }

    if ($redemarrageNecessaire) { Reco 3 'Redémarrer le PC pour terminer les mises à jour / réparations, puis relancer Windows Update une 2e fois.' }
}

# =====================================================================
Etape 'RAPPORT'
# =====================================================================
# Diagnostic seul : rien n'a été nettoyé, on garde la mesure du début (sinon 29,9 Go affiché et 30,0 Go dans l'évolution)
if ($nettoyage) { $espaceFin = EspaceLibreGo } else { $espaceFin = $espaceAvant }
# Espace disque : un seul chiffre, mesuré au début et à la fin de tout l'entretien
$gainEspace = [math]::Round($espaceFin - $espaceAvant, 1)
if ($gainEspace -ge 0.1) { $txtEspace = "$(Nombre-Fr $gainEspace) Go libérés ($(Nombre-Fr $espaceAvant) Go libres avant, $(Nombre-Fr $espaceFin) Go après)" }
else {
    $txtEspace = "$(Nombre-Fr $espaceAvant) Go libres avant, $(Nombre-Fr $espaceFin) Go après : pas de gain visible."
    if (@($Actions | Where-Object { $_.Nom -eq 'Mises à jour Windows' -and $_.Statut -eq 'ok' -and $_.Detail -match 'installée' }).Count -gt 0) {
        $txtEspace += ' Le point de restauration créé par sécurité et les mises à jour installées occupent la place libérée par le nettoyage.'
    } else { $txtEspace += ' Le point de restauration créé par sécurité occupe la place libérée par le nettoyage.' }
}
$duree = (Get-Date) - $debut
if ($duree.TotalMinutes -lt 1) { $dureeTxt = "moins d'une minute" }
elseif ($duree.TotalHours -lt 1) { $dureeTxt = "$($duree.Minutes) min" }
elseif ($duree.Minutes -eq 0) { $dureeTxt = "$([math]::Floor($duree.TotalHours)) h" }
else { $dureeTxt = "$([math]::Floor($duree.TotalHours)) h $($duree.Minutes) min" }

# Attention : ne pas nommer cette fonction H (alias réservé de PowerShell pour Get-History)
function Encoder-Html([string]$s) { [System.Net.WebUtility]::HtmlEncode($s) }
$logoSvg = @'
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1949 1134" role="img" aria-label="2bib Check-up"><g transform="translate(0,0)"><path fill="#0A0A0B" d="M0.0 738.0Q0.0 641.0 24.5 572.5Q49.0 504.0 103.5 451.5Q158.0 399.0 245.0 354.0Q293.0 328.0 321.0 310.0Q349.0 292.0 361.0 273.5Q373.0 255.0 373.0 231.0Q373.0 209.0 363.0 191.5Q353.0 174.0 333.5 164.0Q314.0 154.0 286.0 154.0Q239.0 154.0 211.5 183.5Q184.0 213.0 178.0 269.0L0.0 259.0Q8.0 142.0 82.5 77.0Q157.0 12.0 284.0 12.0Q368.0 12.0 428.0 39.0Q488.0 66.0 519.5 115.0Q551.0 164.0 551.0 229.0Q551.0 285.0 532.0 323.0Q513.0 361.0 472.5 392.0Q432.0 423.0 367.0 458.0Q285.0 502.0 247.0 536.5Q209.0 571.0 206.0 596.0H551.0V738.0ZM920.0 750.0Q863.0 750.0 822.5 726.5Q782.0 703.0 759.0 660.0L756.0 738.0H590.0V28.0H762.0V277.0Q784.0 238.0 824.5 213.0Q865.0 188.0 920.0 188.0Q988.0 188.0 1037.5 223.0Q1087.0 258.0 1114.5 321.0Q1142.0 384.0 1142.0 469.0Q1142.0 554.0 1114.5 617.0Q1087.0 680.0 1037.5 715.0Q988.0 750.0 920.0 750.0ZM866.0 623.0Q910.0 623.0 937.5 582.5Q965.0 542.0 965.0 469.0Q965.0 395.0 938.5 355.0Q912.0 315.0 867.0 315.0Q834.0 315.0 810.0 333.0Q786.0 351.0 774.0 385.5Q762.0 420.0 762.0 469.0Q762.0 517.0 774.0 551.5Q786.0 586.0 809.5 604.5Q833.0 623.0 866.0 623.0ZM1181.0 738.0V200.0H1353.0V738.0ZM1727.0 750.0Q1670.0 750.0 1629.5 726.5Q1589.0 703.0 1566.0 660.0L1563.0 738.0H1397.0V28.0H1569.0V277.0Q1591.0 238.0 1631.5 213.0Q1672.0 188.0 1727.0 188.0Q1795.0 188.0 1844.5 223.0Q1894.0 258.0 1921.5 321.0Q1949.0 384.0 1949.0 469.0Q1949.0 554.0 1921.5 617.0Q1894.0 680.0 1844.5 715.0Q1795.0 750.0 1727.0 750.0ZM1673.0 623.0Q1717.0 623.0 1744.5 582.5Q1772.0 542.0 1772.0 469.0Q1772.0 395.0 1745.5 355.0Q1719.0 315.0 1674.0 315.0Q1641.0 315.0 1617.0 333.0Q1593.0 351.0 1581.0 385.5Q1569.0 420.0 1569.0 469.0Q1569.0 517.0 1581.0 551.5Q1593.0 586.0 1616.5 604.5Q1640.0 623.0 1673.0 623.0Z"/><rect fill="#2A3BFF" x="1192" y="0" width="150" height="150"/><rect fill="#0A0A0B" x="0" y="860" width="1949" height="20"/><path fill="#0A0A0B" d="M58.739999999999995 1129.72Q39.82 1129.72 26.73 1119.8200000000002Q13.639999999999999 1109.92 6.819999999999999 1091.66Q0.0 1073.4 0.0 1048.3200000000002Q0.0 1023.02 6.819999999999999 1004.6500000000001Q13.639999999999999 986.2800000000001 26.73 976.3800000000001Q39.82 966.48 58.739999999999995 966.48Q80.08 966.48 94.6 980.45Q109.12 994.4200000000001 113.96 1019.94L89.76 1021.26Q86.46 1004.98 78.21 996.51Q69.96 988.0400000000001 58.739999999999995 988.0400000000001Q41.8 988.0400000000001 32.89 1003.77Q23.979999999999997 1019.5 23.979999999999997 1048.3200000000002Q23.979999999999997 1077.14 32.89 1092.65Q41.8 1108.16 58.739999999999995 1108.16Q70.84 1108.16 79.42 1098.92Q88.0 1089.68 90.86 1071.8600000000001L114.84 1072.96Q110.88 1099.8 96.03 1114.76Q81.17999999999999 1129.72 58.739999999999995 1129.72ZM180.39999999999998 1126.2V970.0H203.5V1036.88H264.65999999999997V970.0H287.76V1126.2H264.65999999999997V1058.44H203.5V1126.2ZM363.44 1126.2V970.0H459.36V991.7800000000001H386.53999999999996V1037.3200000000002H456.71999999999997V1058.44H386.53999999999996V1104.42H461.12V1126.2ZM586.7399999999999 1129.72Q567.8199999999999 1129.72 554.7299999999999 1119.8200000000002Q541.6399999999999 1109.92 534.8199999999999 1091.66Q527.9999999999999 1073.4 527.9999999999999 1048.3200000000002Q527.9999999999999 1023.02 534.8199999999999 1004.6500000000001Q541.6399999999999 986.2800000000001 554.7299999999999 976.3800000000001Q567.8199999999999 966.48 586.7399999999999 966.48Q608.0799999999999 966.48 622.5999999999999 980.45Q637.1199999999999 994.4200000000001 641.9599999999999 1019.94L617.76 1021.26Q614.4599999999999 1004.98 606.2099999999999 996.51Q597.9599999999999 988.0400000000001 586.7399999999999 988.0400000000001Q569.8 988.0400000000001 560.8899999999999 1003.77Q551.9799999999999 1019.5 551.9799999999999 1048.3200000000002Q551.9799999999999 1077.14 560.8899999999999 1092.65Q569.8 1108.16 586.7399999999999 1108.16Q598.8399999999999 1108.16 607.4199999999998 1098.92Q615.9999999999999 1089.68 618.8599999999999 1071.8600000000001L642.8399999999999 1072.96Q638.8799999999999 1099.8 624.03 1114.76Q609.18 1129.72 586.7399999999999 1129.72ZM708.4 1126.2V970.0H731.4999999999999V1043.48L790.02 970.0H817.9599999999999L762.0799999999999 1038.64L819.7199999999999 1126.2H792.66L747.56 1056.46L731.4999999999999 1076.26V1126.2ZM898.04 1072.3V1051.8400000000001H978.1199999999999V1072.3ZM1114.08 1129.72Q1089.22 1129.72 1075.03 1114.43Q1060.84 1099.14 1060.84 1071.8600000000001V970.0H1083.9399999999998V1072.74Q1083.9399999999998 1089.9 1091.6399999999999 1099.0300000000002Q1099.34 1108.16 1114.08 1108.16Q1128.82 1108.16 1136.52 1099.0300000000002Q1144.22 1089.9 1144.22 1072.74V970.0H1167.32V1071.8600000000001Q1167.32 1099.14 1153.1299999999999 1114.43Q1138.9399999999998 1129.72 1114.08 1129.72ZM1243.0 1126.2V970.0H1291.3999999999999Q1307.6799999999998 970.0 1319.8899999999999 975.94Q1332.1 981.8800000000001 1338.81 992.7700000000001Q1345.52 1003.6600000000001 1345.52 1018.62Q1345.52 1033.58 1338.81 1044.47Q1332.1 1055.3600000000001 1319.8899999999999 1061.19Q1307.6799999999998 1067.02 1291.3999999999999 1067.02H1266.1V1126.2ZM1266.1 1045.24H1288.98Q1305.6999999999998 1045.24 1313.62 1038.42Q1321.54 1031.6000000000001 1321.54 1018.62Q1321.54 1005.4200000000001 1313.62 998.6000000000001Q1305.6999999999998 991.7800000000001 1288.98 991.7800000000001H1266.1Z"/></g></svg>
'@
$nbUrgent = @($Recos | Where-Object { $_.Priorite -eq 1 }).Count
$nbConseil = @($Recos | Where-Object { $_.Priorite -eq 2 }).Count
$titreMode = 'Diagnostic'
if ($Actions.Count -gt 0) { if ($express) { $titreMode = 'Diagnostic et entretien express' } else { $titreMode = 'Diagnostic et entretien' } }

# ---------- Note sur 100 ----------
$nbOptionnel = @($Recos | Where-Object { $_.Priorite -eq 3 }).Count
$score = 100 - 20 * $nbUrgent - 7 * $nbConseil - 2 * $nbOptionnel
# Un point urgent empêche « Bon » : au mieux « Correct » (74). Plafond à 59 jusqu'à la v3.3.
if ($nbUrgent -gt 0 -and $score -gt 74) { $score = 74 }
if ($score -lt 0) { $score = 0 }
if ($score -ge 90) { $scoreTxt = 'Excellent' } elseif ($score -ge 75) { $scoreTxt = 'Bon' } elseif ($score -ge 60) { $scoreTxt = 'Correct' } elseif ($score -ge 40) { $scoreTxt = 'À améliorer' } else { $scoreTxt = 'Critique' }
$scoreClasse = 'ok'; if ($score -lt 75) { $scoreClasse = 'alerte' }; if ($score -lt 60) { $scoreClasse = 'grave' }
# Le verdict prend la même couleur que la note (une seule lecture possible)
$verdictClasse = $scoreClasse
if ($nbUrgent -gt 0) { $verdictTxt = 'Des points importants demandent votre attention' }
elseif ($scoreClasse -eq 'ok') {
    if ($nbConseil -gt 0) { $verdictTxt = 'Ordinateur en bon état, quelques améliorations conseillées' }
    else { $verdictTxt = 'Ordinateur en bon état' }
}
elseif ($scoreClasse -eq 'alerte') { $verdictTxt = 'Ordinateur en état correct, plusieurs améliorations conseillées' }
else { $verdictTxt = 'Plusieurs points demandent votre attention' }

# ---------- Historique du PC (gardé sur le PC lui-même) ----------
$dossierHisto = Join-Path $env:ProgramData '2bib-check-up'
$fichierHisto = Join-Path $dossierHisto 'historique.json'
# Reprise de l'historique de l'ancien nom (Révision, v3.1 et avant) : simple copie, l'ancien dossier n'est pas touché
$ancienHisto = Join-Path $env:ProgramData 'Revision\historique.json'
if (-not (Test-Path $fichierHisto) -and (Test-Path $ancienHisto)) {
    try {
        New-Item -ItemType Directory -Path $dossierHisto -Force | Out-Null
        Copy-Item $ancienHisto $fichierHisto -ErrorAction Stop
        Info 'Historique des passages précédents repris (ancien nom : Révision).'
    } catch { }
}
$historique = @()
if (Test-Path $fichierHisto) {
    try { $historique = @((Get-Content $fichierHisto -Raw -Encoding UTF8 | ConvertFrom-Json) | ForEach-Object { $_ }) } catch { $historique = @() }
}
# Clé de comparaison d'une recommandation : le début de la phrase (avant « : »), chiffres neutralisés.
# Ainsi « Logiciel(s) à mettre à jour : A, B » puis « … : A, C » reste la même recommandation (pas de Résolu + Nouveau).
function Normaliser([string]$t) { ((($t -split ' : ', 2)[0]) -replace '\d+([.,]\d+)?', '#').Trim() }
# Recommandation née d'une étape d'entretien : elle n'est « Résolu » que si cette étape a été refaite (sinon on ne sait pas).
# Elle est alors gardée de côté dans l'historique (Reportees), sans être affichée ni comptée dans la note.
function Origine-Reco([string]$t) {
    if ($t -match '^Mise à jour automatique impossible') { return 'Mises à jour des logiciels' }
    if ($t -match 'lors de l''analyse complète') { return 'Analyse complète' }
    if ($t -match '^Des menaces ont été détectées') { return 'Analyse rapide' }
    if ($t -match 'sfc /scannow') { return 'Fichiers système (SFC)' }
    if ($t -match '^Des erreurs ont été trouvées sur le disque') { return 'Vérification du disque' }
    if ($t -match '^\d+ mise\(s\) à jour Windows à installer|^\d+ pilote\(s\) proposé\(s\) par Windows Update') { return 'Mises à jour Windows' }
    return $null
}
$etapesFaites = @($Actions | Where-Object { $_.Statut -ne 'ignore' } | ForEach-Object { $_.Nom })
# En mode diagnostic, la recherche Windows Update réussie vaut vérification
if ($rWU -and $rWU.Fini -and $rWU.Resultat -and -not $rWU.Resultat.Erreur) { $etapesFaites += 'Mises à jour Windows' }
if ($historique.Count -gt 0) {
    $precedent = $historique[-1]
    $datePrecTxt = [string]$precedent.Date
    try { $datePrecTxt = ([datetime]::ParseExact([string]$precedent.Date, 'yyyy-MM-dd HH:mm', $null)).ToString('dd/MM/yyyy') } catch { }
    $ecart = $score - [int]$precedent.Note
    $signe = ''; if ($ecart -gt 0) { $signe = '+' }
    if ($ecart -eq 0) { $Evolution += "Note : $score/100, identique" } else { $Evolution += "Note : $($precedent.Note) → $score ($signe$ecart)" }
    $Evolution += "Espace libre : $(Nombre-Fr $precedent.EspaceLibreGo) Go → $(Nombre-Fr $espaceFin) Go"
    $precedentes = @($precedent.Recos | ForEach-Object { [string]$_ })
    if ($precedent.Reportees) { $precedentes += @($precedent.Reportees | ForEach-Object { [string]$_ }) }
    $precedentes = @($precedentes | Where-Object { $_ } | Select-Object -Unique)
    $recosAvant = @($precedentes | ForEach-Object { Normaliser $_ })
    $recosMaintenant = @($Recos | ForEach-Object { Normaliser $_.Texte })
    foreach ($p in $precedentes) {
        if ($recosMaintenant -contains (Normaliser $p)) { continue }
        $orig = Origine-Reco $p
        if ($orig -and ($etapesFaites -notcontains $orig)) { $Reportees += $p } else { $Resolus += $p }
    }
    $Nouveaux = @($Recos | Where-Object { $recosAvant -notcontains (Normaliser $_.Texte) } | ForEach-Object { $_.Texte })
}
$historique += [pscustomobject]@{
    Date = (Get-Date -Format 'yyyy-MM-dd HH:mm'); Version = $VersionScript; Mode = $titreMode; Note = $score
    EspaceLibreGo = $espaceFin; Recos = @($Recos | ForEach-Object { $_.Texte }); Reportees = @($Reportees)
}
if ($historique.Count -gt 30) { $historique = @($historique | Select-Object -Last 30) }
try {
    New-Item -ItemType Directory -Path $dossierHisto -Force | Out-Null
    [IO.File]::WriteAllText($fichierHisto, (ConvertTo-Json -InputObject @($historique) -Depth 5), (New-Object Text.UTF8Encoding($false)))
} catch { Info "Historique non enregistré : $($_.Exception.Message)" }

# Polices Geist (SIL OFL 1.1) embarquées dans le rapport : il reste un seul fichier, lisible hors ligne.
# Si le dossier ressources est absent, le rapport utilise Segoe UI.
$policesCss = ''
foreach ($pol in @(@('Geist', 'geist.woff2'), @('Geist Mono', 'geist-mono.woff2'))) {
    $fPol = Join-Path (Join-Path $PSScriptRoot 'ressources') $pol[1]
    if (Test-Path $fPol) {
        $b64 = [Convert]::ToBase64String([IO.File]::ReadAllBytes($fPol))
        $policesCss += "@font-face{font-family:`"$($pol[0])`";src:url(data:font/woff2;base64,$b64) format(`"woff2`");font-weight:100 900;font-style:normal}"
    }
}
$css = @'
:root{--encre:#0A0A0B;--bleu:#2A3BFF;--texte-2:#3D4047;--releve:#5B5F66;--filet:#D9DBE0;--fond-2:#F4F5F7;--grille-1:#E3E7FF;--grille-2:#F3F5FF;--ok:#0E9F6E;--ok-t:#0E7C57;--al:#F08C00;--al-t:#B45F00;--gr:#B42318;--sans:"Geist","Segoe UI",Arial,sans-serif;--mono:"Geist Mono",Consolas,"Courier New",monospace}
*{box-sizing:border-box}
body{font-family:var(--sans);color:var(--encre);background:var(--fond-2);margin:0;padding:32px 16px;line-height:1.5;font-size:14px;-webkit-font-smoothing:antialiased}
.page{max-width:860px;margin:0 auto;background:#fff;padding:40px 48px 32px;border:1px solid var(--filet);counter-reset:s}
.releve{font-family:var(--mono);font-size:11px;letter-spacing:1px;text-transform:uppercase;color:var(--releve);line-height:1.45}
.haut{display:flex;justify-content:space-between;align-items:flex-start;gap:24px;margin-bottom:40px}
.logo svg{height:52px;width:auto;display:block}
.haut .releve{text-align:right;padding-top:4px}
h1{font-size:30px;line-height:1.08;letter-spacing:-.03em;font-weight:700;margin:0 0 8px}
.sous{margin:0 0 28px}
.bilan{display:flex;align-items:flex-end;gap:32px;padding-bottom:4px}
.chiffre{display:flex;align-items:baseline;gap:10px;flex:none}
.chiffre .nb{font-weight:800;font-size:96px;line-height:.8;letter-spacing:-.06em}
.chiffre .sur{font-size:12px;color:var(--encre)}
.verdict{flex:1;border-left:3px solid var(--ok);padding:2px 0 2px 16px;display:flex;flex-direction:column;gap:4px}
.verdict .etat{font-weight:500}
.verdict p{margin:0;font-size:17px;font-weight:600;letter-spacing:-.01em;line-height:1.3}
.bilan.ok .verdict{border-color:var(--ok)}.bilan.ok .etat{color:var(--ok-t)}
.bilan.alerte .verdict{border-color:var(--al)}.bilan.alerte .etat{color:var(--al-t)}
.bilan.grave .verdict{border-color:var(--gr)}.bilan.grave .etat{color:var(--gr)}
.trait{display:flex;align-items:stretch;height:64px;margin:18px 0 4px;background-color:#fff;background-image:linear-gradient(var(--grille-1) 1px,transparent 1px),linear-gradient(90deg,var(--grille-1) 1px,transparent 1px),linear-gradient(var(--grille-2) 1px,transparent 1px),linear-gradient(90deg,var(--grille-2) 1px,transparent 1px);background-size:40px 40px,40px 40px,8px 8px,8px 8px;background-position:0 4px}
.trait .plat{flex:1;border-bottom:2px solid var(--encre);height:49px}
.trait .plat.droite{flex:0 0 14%}
.trait svg{display:block;width:44px;height:64px;flex:none;overflow:visible}
h2{counter-increment:s;display:flex;align-items:baseline;gap:14px;font-size:20px;line-height:1.2;letter-spacing:-.02em;font-weight:700;margin:40px 0 12px;padding-bottom:10px;border-bottom:1px solid var(--encre)}
h2::before{content:counter(s,decimal-leading-zero);font-family:var(--mono);font-size:11px;font-weight:400;letter-spacing:1px;color:var(--releve)}
ul.evo{list-style:none;padding:0;margin:0}ul.evo li{padding:8px 0;border-bottom:1px solid var(--filet)}
.ok-txt,.nv-txt{font-family:var(--mono);font-size:11px;letter-spacing:1px;text-transform:uppercase}
.ok-txt{color:var(--ok-t)}.nv-txt{color:var(--al-t)}
table{width:100%;border-collapse:collapse}td,th{text-align:left;padding:8px 10px 8px 0;border-bottom:1px solid var(--filet);vertical-align:top}
th{font-family:var(--mono);color:var(--releve);font-weight:400;font-size:11px;text-transform:uppercase;letter-spacing:1px}
td.lab{width:34%;color:var(--texte-2)}
.pastille{display:inline-block;width:8px;height:8px;margin-right:10px;vertical-align:1px;background:#D9DBE0}
.p-ok{background:var(--ok)}.p-alerte{background:var(--al)}.p-grave,.p-echec{background:var(--gr)}.p-info{background:#9AA0A8}.p-ignore{background:#D9DBE0}
.reco{display:flex;gap:16px;padding:11px 0;border-bottom:1px solid var(--filet)}
.reco .tag{flex:0 0 112px;font-family:var(--mono);font-size:11px;letter-spacing:1px;text-transform:uppercase;padding-top:2px;white-space:nowrap}
.reco .tag::before{content:"";display:inline-block;width:8px;height:8px;margin-right:8px;vertical-align:0}
.r1 .tag{color:var(--gr)}.r1 .tag::before{background:var(--gr)}
.r2 .tag{color:var(--al-t)}.r2 .tag::before{background:var(--al)}
.r3 .tag{color:var(--releve)}.r3 .tag::before{background:#9AA0A8}
.note{font-size:13px;color:var(--texte-2);margin:10px 0}
ul.liste{columns:2;column-gap:32px;color:var(--texte-2);padding:0;margin:0;list-style:none}
ul.liste li{padding:5px 0 5px 18px;position:relative;break-inside:avoid}
ul.liste li::before{content:"";position:absolute;left:0;top:12px;width:6px;height:6px;background:var(--encre)}
.pied{margin-top:44px;padding-top:12px;border-top:1px solid var(--encre);display:flex;justify-content:space-between;gap:16px;flex-wrap:wrap}
.pied .releve{text-transform:none;letter-spacing:.2px}
*{-webkit-print-color-adjust:exact;print-color-adjust:exact}
td{overflow-wrap:break-word}table.dem td:first-child{overflow-wrap:anywhere}table.dem td:last-child{white-space:nowrap}
@media (max-width:640px){body{padding:0;background:#fff}.page{padding:20px 16px;border:0}.haut{margin-bottom:28px}.logo svg{height:40px}h1{font-size:23px}.bilan{flex-direction:column;align-items:stretch;gap:14px}.chiffre .nb{font-size:72px}.trait .plat.droite{flex-basis:10%}td.lab{width:42%}td,th{padding:7px 6px 7px 0}table.dem td:nth-child(3),table.dem th:nth-child(3){display:none}ul.liste{columns:1}.reco{flex-direction:column;gap:4px}.reco .tag{flex:none}}
@page{size:A4;margin:14mm 14mm 16mm}
@media print{body{background:#fff;padding:0}.page{border:0;padding:0;max-width:none}h2{break-after:avoid}tr,.reco,.bilan,.trait{break-inside:avoid}}
'@

$sb = New-Object System.Text.StringBuilder
$traitSvg = '<div class="trait" aria-hidden="true"><span class="plat"></span><svg viewBox="0 0 44 64"><polyline points="0,48 14,8 30,62 40,48 44,48" fill="none" stroke="#0A0A0B" stroke-width="2" stroke-linejoin="miter"/><rect x="8" y="2" width="12" height="12" fill="#2A3BFF"/></svg><span class="plat droite"></span></div>'
[void]$sb.Append("<!DOCTYPE html><html lang=`"fr`"><head><meta charset=`"utf-8`"><meta name=`"viewport`" content=`"width=device-width, initial-scale=1`"><title>$(Encoder-Html "$NomOutil - $titreMode - $env:COMPUTERNAME")</title><style>$policesCss$css</style></head><body><div class=`"page`">")
[void]$sb.Append("<div class=`"haut`"><div class=`"logo`">$logoSvg</div><div class=`"releve`">Rapport<br>$(Get-Date -Format 'dd/MM/yyyy · HH:mm')</div></div>")
[void]$sb.Append("<h1>$(Encoder-Html $titreMode) de l'ordinateur</h1>")
[void]$sb.Append("<p class=`"sous releve`">$(Encoder-Html $modele) &middot; $(Encoder-Html $env:COMPUTERNAME) &middot; durée $(Encoder-Html $dureeTxt)</p>")
[void]$sb.Append("<div class=`"bilan $verdictClasse`"><div class=`"chiffre`"><span class=`"nb`">$score</span><span class=`"sur releve`">/ 100</span></div><div class=`"verdict`"><span class=`"etat releve`">$(Encoder-Html $scoreTxt)</span><p>$(Encoder-Html $verdictTxt)</p></div></div>")
[void]$sb.Append($traitSvg)
if ($Evolution.Count -gt 0) {
    [void]$sb.Append("<h2>Depuis le dernier check-up ($(Encoder-Html $datePrecTxt))</h2><ul class=`"evo`">")
    foreach ($ev in $Evolution) { [void]$sb.Append("<li>$(Encoder-Html $ev)</li>") }
    foreach ($ev in $Resolus)  { [void]$sb.Append("<li><span class=`"ok-txt`">Résolu</span> : $(Encoder-Html $ev)</li>") }
    foreach ($ev in $Nouveaux) { [void]$sb.Append("<li><span class=`"nv-txt`">Nouveau</span> : $(Encoder-Html $ev)</li>") }
    if ($Resolus.Count -eq 0 -and $Nouveaux.Count -eq 0) { [void]$sb.Append('<li>Aucun changement dans les recommandations.</li>') }
    [void]$sb.Append('</ul>')
}

[void]$sb.Append('<h2>Recommandations</h2>')
if ($Recos.Count -eq 0) { [void]$sb.Append('<p>Aucune recommandation particulière.</p>') }
foreach ($r in ($Recos | Sort-Object Priorite)) {
    $tag = switch ($r.Priorite) { 1 { 'Urgent' } 2 { 'Conseillé' } default { 'Optionnel' } }
    [void]$sb.Append("<div class=`"reco r$($r.Priorite)`"><span class=`"tag`">$tag</span><span>$(Encoder-Html $r.Texte)</span></div>")
}

if ($Actions.Count -gt 0) {
    [void]$sb.Append('<h2>Ce qui a été fait</h2><table>')
    foreach ($a in $Actions) {
        [void]$sb.Append("<tr><td class=`"lab`"><span class=`"pastille p-$($a.Statut)`"></span>$(Encoder-Html $a.Nom)</td><td>$(Encoder-Html $a.Detail)</td></tr>")
    }
    [void]$sb.Append("<tr><td class=`"lab`"><span class=`"pastille p-info`"></span>Espace disque</td><td>$(Encoder-Html $txtEspace)</td></tr></table>")
    if ($express) { [void]$sb.Append('<p class="note">Entretien express : la réparation de Windows, les mises à jour et l''analyse antivirus complète ne sont pas incluses. Elles font partie de l''entretien complet.</p>') }
}

foreach ($section in $Diag.Keys) {
    [void]$sb.Append("<h2>$(Encoder-Html $section)</h2><table>")
    foreach ($l in $Diag[$section]) {
        [void]$sb.Append("<tr><td class=`"lab`"><span class=`"pastille p-$($l.Etat)`"></span>$(Encoder-Html $l.Label)</td><td>$(Encoder-Html $l.Valeur)</td></tr>")
    }
    [void]$sb.Append('</table>')
}

if ($Demarrage.Count -gt 0) {
    [void]$sb.Append('<h2>Programmes lancés au démarrage</h2><table class="dem"><tr><th>Programme</th><th>Éditeur</th><th>Origine</th><th>État</th></tr>')
    if ($nbFacultatif -gt 0) { [void]$sb.Append('<p class="note">« Facultatif » : logiciel connu et sans danger. Si vous ne vous en servez pas tous les jours, vous pouvez le désactiver au démarrage pour que le PC démarre plus vite (Gestionnaire des tâches &gt; Applications de démarrage). Il restera utilisable normalement.</p>') }
    $ordre = @{ 'actif' = 0; 'facultatif' = 1; 'à garder' = 2; 'désactivé' = 3 }
    foreach ($p in ($Demarrage | Sort-Object @{ Expression = { $ordre[$_.Etat] } }, Nom)) {
        $cl = 'info'; if ($p.Etat -eq 'à garder') { $cl = 'ok' } elseif ($p.Etat -eq 'désactivé') { $cl = 'ignore' }
        if ($p.Etat -eq 'actif' -and ($p.Editeur -eq 'NON SIGNÉ' -or $p.Editeur -eq 'lance un script')) { $cl = 'alerte' }
        [void]$sb.Append("<tr><td><span class=`"pastille p-$cl`"></span>$(Encoder-Html $p.Nom)</td><td>$(Encoder-Html $p.Editeur)</td><td>$(Encoder-Html $p.Source)</td><td>$(Encoder-Html $p.Etat)</td></tr>")
    }
    [void]$sb.Append('</table>')
}
if ($PeripheriquesErreur.Count -gt 0) {
    [void]$sb.Append('<h2>Périphériques en erreur</h2><table><tr><th>Périphérique</th><th>Problème</th></tr>')
    foreach ($pe in $PeripheriquesErreur) { [void]$sb.Append("<tr><td><span class=`"pastille p-alerte`"></span>$(Encoder-Html $pe.Nom)</td><td>$(Encoder-Html $pe.Probleme)</td></tr>") }
    [void]$sb.Append('</table>')
}
if ($MajRestantes.Count -gt 0) {
    [void]$sb.Append('<h2>Logiciels à mettre à jour</h2><ul class="liste">')
    foreach ($m in $MajRestantes) { [void]$sb.Append("<li>$(Encoder-Html $m.Nom) ($(Encoder-Html (Texte-Versions $m)))</li>") }
    [void]$sb.Append('</ul>')
}
if ($MajWindows.Count -gt 0) {
    $titreMW = 'Mises à jour Windows en attente'; if ($Actions.Count -gt 0) { $titreMW = 'Mises à jour Windows installées' }
    [void]$sb.Append("<h2>$titreMW</h2><ul class=`"liste`" style=`"columns:1`">")
    foreach ($t in $MajWindows) { [void]$sb.Append("<li>$(Encoder-Html $t)</li>") }
    [void]$sb.Append('</ul>')
}
[void]$sb.Append("<div class=`"pied`"><span class=`"releve`">Rapport généré par $NomOutil v$VersionScript</span><span class=`"releve`">Journal technique : $(Encoder-Html (Split-Path $journal -Leaf))</span></div>")
[void]$sb.Append('</div></body></html>')

$nomHtml = "$NomOutil $env:COMPUTERNAME $horodatage.html"   # sans accent : évite les soucis en pièce jointe
$htmlRapports = Join-Path $dossierRapports $nomHtml
$htmlBureau = Join-Path $bureau $nomHtml
[IO.File]::WriteAllText($htmlRapports, $sb.ToString(), (New-Object Text.UTF8Encoding($true)))
try { Copy-Item $htmlRapports $htmlBureau -Force -ErrorAction Stop } catch { $htmlBureau = $htmlRapports }

# ---------- Version PDF du rapport (avec Edge, présent sur tous les Windows 10/11) ----------
$pdfRapports = [IO.Path]::ChangeExtension($htmlRapports, '.pdf')
$pdfBureau = $null
$edge = @("${env:ProgramFiles(x86)}\Microsoft\Edge\Application\msedge.exe", "$env:ProgramFiles\Microsoft\Edge\Application\msedge.exe") |
    Where-Object { Test-Path $_ } | Select-Object -First 1
if ($edge) {
    Info 'Création de la version PDF du rapport...'
    $profilEdge = Join-Path $env:TEMP '2bib-check-up-edge'
    $url = ([Uri]$htmlRapports).AbsoluteUri
    $argsEdge = "--headless --disable-gpu --no-first-run --no-default-browser-check --user-data-dir=`"$profilEdge`" --no-pdf-header-footer --print-to-pdf-no-header --print-to-pdf=`"$pdfRapports`" `"$url`""
    $null = Lancer-Exe -Exe $edge -Arguments $argsEdge -Minutes 2
    # Edge écrit parfois le PDF juste après la fin de son processus : attendre jusqu'à 30 s
    for ($i = 0; $i -lt 30 -and -not ((Test-Path $pdfRapports) -and (Get-Item $pdfRapports).Length -gt 0); $i++) { Start-Sleep -Seconds 1 }
    if (Chemin-SansLien $profilEdge) { $null = Parcourir-SansLien $profilEdge $true; try { [IO.Directory]::Delete($profilEdge, $false) } catch { } }
    if (Test-Path $pdfRapports) {
        $pdfBureau = [IO.Path]::ChangeExtension($htmlBureau, '.pdf')
        try { Copy-Item $pdfRapports $pdfBureau -Force -ErrorAction Stop } catch { $pdfBureau = $pdfRapports }
    } else { Info 'PDF non créé : ouvrir le rapport HTML et faire Ctrl+P > Enregistrer au format PDF.' }
}

# ---------- Résumé à l'écran ----------
Write-Host ''
Info "Durée : $dureeTxt"
if ($nettoyage) { Info "Espace disque : $txtEspace" }
Write-Host ''
switch ($verdictClasse) {
    'ok'     { Write-Host "  $verdictTxt" -ForegroundColor Green }
    'alerte' { Write-Host "  $verdictTxt" -ForegroundColor Yellow }
    default  { Write-Host "  $verdictTxt" -ForegroundColor Red }
}
foreach ($r in ($Recos | Sort-Object Priorite)) {
    $c = switch ($r.Priorite) { 1 { 'Red' } 2 { 'Yellow' } default { 'Gray' } }
    Write-Host "   - $($r.Texte)" -ForegroundColor $c
}
Write-Host ''
Write-Host '  ' -NoNewline
switch ($scoreClasse) {
    'ok'     { Write-Host " $score/100 · $($scoreTxt.ToUpper()) " -BackgroundColor DarkGreen -ForegroundColor White }
    'alerte' { Write-Host " $score/100 · $($scoreTxt.ToUpper()) " -BackgroundColor Yellow -ForegroundColor Black }
    default  { Write-Host " $score/100 · $($scoreTxt.ToUpper()) " -BackgroundColor DarkRed -ForegroundColor White }
}
Write-Host ''
Info "Rapport (copié sur le Bureau) : $htmlBureau"
if ($pdfBureau) { Info "Version PDF : $pdfBureau" }
Info "Journal technique : $journal"

Stop-Transcript | Out-Null
try { [Win32.Power]::SetThreadExecutionState([uint32]2147483648) | Out-Null } catch { }

Start-Process $htmlBureau
if ($nettoyage -and $qReboot) {
    Write-Host ''
    Write-Host '  Redémarrage dans 60 secondes. Fermez cette fenêtre pour annuler.' -ForegroundColor Cyan
    Start-Sleep -Seconds 60
    Restart-Computer -Force
} else {
    if ($nettoyage) {
        Info 'Ouverture des fenêtres pour les étapes manuelles (applications, démarrage)...'
        Start-Process 'ms-settings:appsfeatures'
        Start-Process taskmgr
    }
    Read-Host '  Terminé. Appuyez sur Entrée pour fermer'
}
