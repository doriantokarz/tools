#!/bin/bash
set -euo pipefail

###############################################################################
# Script de création d'utilisateur Ubuntu automatisé
# Fonctionnalités:
#   - Création d'utilisateur avec adduser et --force-badname
#   - Sélection de groupes supplémentaires
#   - Copie de clé publique SSH
###############################################################################

set -euo pipefail

# Couleurs pour l'affichage
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

# Fonction pour afficher les erreurs
error() {
    echo -e "${RED}[ERREUR]${NC} $1" >&2
    exit 1
}

# Fonction pour afficher les informations
info() {
    echo -e "${BLUE}[INFO]${NC} $1"
}

# Fonction pour afficher les succès
success() {
    echo -e "${GREEN}[SUCCÈS]${NC} $1"
}

# Fonction pour afficher les avertissements
warning() {
    echo -e "${YELLOW}[ATTENTION]${NC} $1"
}

# Vérification des droits root
if [[ $EUID -ne 0 ]]; then
    error "Ce script doit être exécuté en tant que root"
fi

###############################################################################
# SECTION 1: Collecte des informations utilisateur
###############################################################################

echo -e "\n${BLUE}=== Création d'un nouvel utilisateur Ubuntu ===${NC}\n"

# Demander le nom d'utilisateur
read -p "Nom d'utilisateur à créer: " username

# Vérifier si l'utilisateur existe déjà
if id "$username" &>/dev/null; then
    error "L'utilisateur '$username' existe déjà"
fi

# Demander le prénom et nom (gecos)
read -p "Prénom et nom (optionnel, appuyez sur Entrée pour ignorer): " gecos
gecos="${gecos:-$username}"

# Demander le shell
read -p "Shell par défaut (appuyez sur Entrée pour /bin/bash): " shell
shell="${shell:-/bin/bash}"

# Vérifier si le shell existe
if [[ ! -x "$shell" ]]; then
    error "Le shell '$shell' n'existe pas ou n'est pas exécutable"
fi

###############################################################################
# SECTION 2: Sélection des groupes
###############################################################################

echo -e "\n${BLUE}--- Sélection des groupes supplémentaires ---${NC}\n"

# Liste des groupes courants recommandés
declare -a GROUPS_LIST=(
    "sudo:Accès aux droits administrateur"
    "docker:Accès à Docker"
)

# Tableau pour stocker les groupes sélectionnés
selected_groups=()

echo "Groupes disponibles (entrée: numéro ou 'n' pour ignorer):"
echo ""

for i in "${!GROUPS_LIST[@]}"; do
    IFS=':' read -r group_name group_desc <<< "${GROUPS_LIST[$i]}"
    
    # Vérifier si le groupe existe sur le système
    if getent group "$group_name" &>/dev/null; then
        echo "  $((i+1))) $group_name - $group_desc"
    else
        echo "  $((i+1))) $group_name - $group_desc ${YELLOW}(n'existe pas)${NC}"
    fi
done

echo ""
echo "Entrez les numéros des groupes séparés par des espaces (ex: 1 2 3)"
echo "Ou appuyez sur Entrée pour ne sélectionner aucun groupe:"
read -p "> " group_input

# Parser les entrées
if [[ -n "$group_input" ]]; then
    for num in $group_input; do
        if [[ $num -ge 1 && $num -le ${#GROUPS_LIST[@]} ]]; then
            IFS=':' read -r group_name _ <<< "${GROUPS_LIST[$((num-1))]}"
            if getent group "$group_name" &>/dev/null; then
                selected_groups+=("$group_name")
            else
                warning "Le groupe '$group_name' n'existe pas sur le système, il sera ignoré"
            fi
        else
            warning "Numéro invalide: $num"
        fi
    done
fi

# Afficher les groupes sélectionnés
if [[ ${#selected_groups[@]} -gt 0 ]]; then
    info "Groupes sélectionnés: ${selected_groups[*]}"
else
    info "Aucun groupe supplémentaire sélectionné"
fi

###############################################################################
# SECTION 3: Clé SSH
###############################################################################

echo -e "\n${BLUE}--- Configuration de la clé SSH ---${NC}\n"

use_ssh_key=false
ssh_key_path=""

read -p "Voulez-vous ajouter une clé SSH publique? (o/n) [n]: " add_ssh
if [[ "$add_ssh" =~ ^[Oo]$ ]]; then
    read -p "Chemin de la clé publique (fichier .pub): " ssh_key_path
    
    # Vérifier si le fichier existe
    if [[ ! -f "$ssh_key_path" ]]; then
        error "Le fichier '$ssh_key_path' n'existe pas"
    fi
    
    # Vérifier que c'est une clé SSH valide
    if ! grep -q "ssh-" "$ssh_key_path"; then
        error "Le fichier ne semble pas contenir une clé SSH valide"
    fi
    
    use_ssh_key=true
    info "Clé SSH trouvée: $(head -c 50 "$ssh_key_path")..."
fi

###############################################################################
# SECTION 4: Résumé et confirmation
###############################################################################

# Demander le mot de passe à définir (en dur ou en clair)
read -s -p "Mot de passe à définir pour l'utilisateur: " user_password
echo ""

echo -e "\n--- Résumé de la configuration ---\n"
echo "Utilisateur:        $username"
echo "Gecos:              $gecos"
echo "Shell:              $shell"
echo "Groupes:            ${selected_groups[*]:-aucun}"
echo "Clé SSH:            ${use_ssh_key:+Oui ($ssh_key_path):Non}"
echo ""
read -p "Confirmer la création? (o/n) [n]: " confirm
if [[ ! "$confirm" =~ ^[Oo]$ ]]; then
    echo "Création annulée"
    exit 0
fi

###############################################################################
# SECTION 5: Création de l'utilisateur
###############################################################################

echo "Création de l'utilisateur '$username'..."
adduser --force-badname --gecos "$gecos" --shell "$shell" --disabled-password "$username"

# Définition du mot de passe (non interactif)
echo "${username}:${user_password}" | chpasswd

# Ajout aux groupes sélectionnés
if [[ ${#selected_groups[@]} -gt 0 ]]; then
    for group in "${selected_groups[@]}"; do
        usermod -a -G "$group" "$username"
    done
fi

# Ajouter la clé SSH si fournie
if [[ "$use_ssh_key" == true ]]; then
    info "Configuration de la clé SSH..."
    
    # Créer le répertoire .ssh
    ssh_dir="/home/$username/.ssh"
    mkdir -p "$ssh_dir"
    chmod 700 "$ssh_dir"
    
    # Copier la clé publique
    authorized_keys="$ssh_dir/authorized_keys"
    cat "$ssh_key_path" >> "$authorized_keys"
    chmod 600 "$authorized_keys"
    
    # Définir le propriétaire
    chown -R "$username:$username" "$ssh_dir"
    
    success "Clé SSH configurée dans $authorized_keys"
fi

###############################################################################
# SECTION 6: Affichage des informations finales
###############################################################################

echo -e "\n${GREEN}=== Création terminée avec succès ===${NC}\n"

echo "Informations de l'utilisateur créé:"
echo "  Utilisateur:     $username"
echo "  Répertoire home: /home/$username"
echo "  Shell:           $shell"
echo "  Groupes:         $(id -G -n "$username")"
echo ""

if [[ "$use_ssh_key" == true ]]; then
    echo "Accès SSH:"
    echo "  ssh $username@<host>"
    echo ""
fi

echo "Pour re-définir un mot de passe:"
echo "  passwd $username"
echo ""

success "Prêt!"
