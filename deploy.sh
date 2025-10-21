#!/usr/bin/env bash

################################################################################
# Description: Deployment automation for Dockerized applications
# This script helps deploy applications using Docker by:
# 1. Cloning your code from Git
# 2. Setting up Docker on the server if needed
# 3. Deploying your application in containers
# 4. Setting up Nginx as a reverse proxy
# Author: Emmanuel Karingi Kariithi
# Usage: ./deploy.sh [--cleanup]
################################################################################

# exit immediately if any command fails
set -euo pipefail

# set up script directory and log file
readonly SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
readonly LOG_FILE="${SCRIPT_DIR}/deploy_$(date +%Y%m%d_%H%M%S).log"

# color codes for pretty output
readonly RED='\033[0;31m'
readonly GREEN='\033[0;32m'
readonly YELLOW='\033[1;33m'
readonly NC='\033[0m'  # No Color

# logging functions, display messages in color and save to log file
log() {
    echo -e "${GREEN}[INFO]${NC} $(date '+%Y-%m-%d %H:%M:%S') - $*" | tee -a "$LOG_FILE"
}

error() {
    echo -e "${RED}[ERROR]${NC} $(date '+%Y-%m-%d %H:%M:%S') - $*" | tee -a "$LOG_FILE" >&2
}

warn() {
    echo -e "${YELLOW}[WARN]${NC} $(date '+%Y-%m-%d %H:%M:%S') - $*" | tee -a "$LOG_FILE"
}

# run commands and log their output
run_and_log() {
    local description="$1"
    shift
    local command=("$@")
    
    log "Starting: $description"
    log "Command: ${command[*]}"
    
    # execute command and show output in terminal and save to log file
    if "${command[@]}" 2>&1 | tee -a "$LOG_FILE"; then
        log "Completed: $description"
        return 0
    else
        local exit_code=${PIPESTATUS[0]}
        error "Failed: $description (exit code: $exit_code)"
        return $exit_code
    fi
}

# cleanup function, run when script exits
cleanup() {
    local exit_code=$?
    if [ $exit_code -ne 0 ]; then
        error "Script failed with exit code $exit_code"
        error "Check $LOG_FILE for details"
    else
        log "Script completed successfully!"
    fi
}
trap cleanup EXIT  # ensure cleanup runs no matter how script exits

# check if inputs are correct
validate_not_empty() {
    local value="$1" field_name="$2"
    [ -z "$value" ] && { error "$field_name cannot be empty"; return 1; }
    return 0
}

validate_url() {
    [[ "$1" =~ ^(https://|git@) ]] || { error "Invalid URL format. Must start with https:// or git@"; return 1; }
    return 0
}

validate_ip() {
    [[ "$1" =~ ^[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}$ ]] || [[ "$1" =~ ^[a-zA-Z0-9.-]+$ ]] || { error "Invalid IP/hostname"; return 1; }
    return 0
}

validate_port() {
    [[ "$1" =~ ^[0-9]+$ ]] && [ "$1" -ge 1 ] && [ "$1" -le 65535 ] || { error "Invalid port (1-65535)"; return 1; }
    return 0
}

validate_file_exists() {
    [ -f "$1" ] && [ -r "$1" ] || { error "$2 not found or not readable: $1"; return 1; }
    return 0
}

# ask user for information needed for deployment
collect_user_input() {
    log "Collecting deployment parameters..."
    echo ""
    
    # git repository URL
    while true; do
        read -p "Enter Git Repository URL: " GIT_REPO_URL
        if validate_not_empty "$GIT_REPO_URL" "Git Repository URL" && validate_url "$GIT_REPO_URL"; then
            break
        fi
        warn "Please try again"
    done

    # Personal Access Token (hidden input)
    while true; do
        read -sp "Enter Personal Access Token: " GIT_PAT
        echo ""
        if validate_not_empty "$GIT_PAT" "Personal Access Token"; then
            break
        fi
        warn "Please try again"
    done

    # branch name (default to main)
    read -p "Enter branch name [main]: " input_branch
    GIT_BRANCH="${input_branch:-main}"
    log "Using branch: $GIT_BRANCH"

    # SSH connection details
    while true; do
        read -p "Enter SSH username: " SSH_USERNAME
        if validate_not_empty "$SSH_USERNAME" "SSH Username"; then
            break
        fi
        warn "Please try again"
    done

    while true; do
        read -p "Enter server IP/hostname: " SSH_SERVER_IP
        if validate_not_empty "$SSH_SERVER_IP" "Server IP" && validate_ip "$SSH_SERVER_IP"; then
            break
        fi
        warn "Please try again"
    done

    while true; do
        read -p "Enter SSH key path: " SSH_KEY_PATH
        SSH_KEY_PATH=$(eval echo "$SSH_KEY_PATH")
        if validate_not_empty "$SSH_KEY_PATH" "SSH Key Path" && validate_file_exists "$SSH_KEY_PATH" "SSH key"; then
            break
        fi
        warn "Please try again"
    done

    # application port
    while true; do
        read -p "Enter application port: " APP_PORT
        if validate_not_empty "$APP_PORT" "Application Port" && validate_port "$APP_PORT"; then
            break
        fi
        warn "Please try again"
    done

    # set derived values

    # extract app name from git URL
    APP_NAME=$(basename "$GIT_REPO_URL" .git)
    LOCAL_CLONE_DIR="${SCRIPT_DIR}/${APP_NAME}"
    REMOTE_DEPLOY_DIR="/opt/${APP_NAME}"

    # show summary and confirm
    echo ""
    log "Deployment Summary:"
    log "Repository: $GIT_REPO_URL"
    log "Branch: $GIT_BRANCH"
    log "Server: $SSH_USERNAME@$SSH_SERVER_IP"
    log "Application: $APP_NAME (Port: $APP_PORT)"
    log "Local Dir: $LOCAL_CLONE_DIR"
    log "Remote Dir: $REMOTE_DEPLOY_DIR"
    echo ""

    read -p "Proceed with deployment? (yes/no): " confirmation
    if [[ "${confirmation,,}" != "yes" ]]; then
        log "Deployment cancelled by user"
        exit 0
    fi
}

# run commands on remote server via SSH
ssh_execute() {
    local command="$1"
    local description="${2:-$command}"
    
    if [ -n "$description" ]; then
        log "Executing: $description"
    fi
    
    # connect to server and run command
    ssh -i "$SSH_KEY_PATH" \
        -o StrictHostKeyChecking=no \
        -o ConnectTimeout=10 \
        -o BatchMode=yes \
        -o LogLevel=ERROR \
        "$SSH_USERNAME@$SSH_SERVER_IP" \
        "$command" 2>&1 | tee -a "$LOG_FILE"
    
    return ${PIPESTATUS[0]}
}

# test the server connection
test_ssh_connectivity() {
    log "Testing SSH connection to $SSH_USERNAME@$SSH_SERVER_IP..."
    
    # ensure SSH key has correct permissions
    if [ "$(stat -c '%a' "$SSH_KEY_PATH" 2>/dev/null || stat -f '%A' "$SSH_KEY_PATH")" != "600" ]; then
        log "Setting SSH key permissions..."
        chmod 600 "$SSH_KEY_PATH" 2>&1 | tee -a "$LOG_FILE" || { error "Failed to set SSH key permissions"; return 1; }
    fi

    # try to connect and run a simple command
    if ! ssh_execute "echo 'SSH connection successful'" "Testing SSH connection"; then
        error "SSH connection failed"
        error "Please verify:"
        error "  - Server IP: $SSH_SERVER_IP"
        error "  - SSH username: $SSH_USERNAME" 
        error "  - SSH key: $SSH_KEY_PATH"
        error "  - Server accessibility"
        return 1
    fi
    
    log "SSH connection established successfully"
    return 0
}

# add authentication token to Git URL
construct_authenticated_url() {
    local repo_url="$1" token="$2"
    if [[ "$repo_url" =~ ^https:// ]]; then
        echo "$repo_url" | sed "s|https://|https://${token}@|"
    else
        echo "$repo_url"
    fi
}

# clone or update the code repository
clone_or_update_repo() {
    log "Cloning/updating repository..."
    local auth_url
    auth_url=$(construct_authenticated_url "$GIT_REPO_URL" "$GIT_PAT")

    if [ -d "$LOCAL_CLONE_DIR" ]; then
        log "Directory exists, updating repository..."
        cd "$LOCAL_CLONE_DIR" || { error "Cannot access $LOCAL_CLONE_DIR"; return 1; }
        
        log "Fetching latest changes..."
        if git fetch origin 2>&1 | tee -a "$LOG_FILE"; then
            log "Checking out branch: $GIT_BRANCH"
            if git checkout "$GIT_BRANCH" 2>&1 | tee -a "$LOG_FILE"; then
                log "Pulling latest changes..."
                if git pull origin "$GIT_BRANCH" 2>&1 | tee -a "$LOG_FILE"; then
                    log "Repository updated successfully"
                else
                    error "Failed to pull latest changes"
                    return 1
                fi
            else
                error "Failed to checkout branch $GIT_BRANCH"
                return 1
            fi
        else
            error "Failed to fetch from remote repository"
            return 1
        fi
    else

        log "Cloning repository to $LOCAL_CLONE_DIR..."
        if git clone -b "$GIT_BRANCH" --single-branch "$auth_url" "$LOCAL_CLONE_DIR" 2>&1 | tee -a "$LOG_FILE"; then
            cd "$LOCAL_CLONE_DIR" || { error "Cannot access cloned directory"; return 1; }
            log "Repository cloned successfully"
        else
            error "Failed to clone repository"
            return 1
        fi
    fi

    # check if Docker configuration files exist
    if [ -f "Dockerfile" ] || [ -f "docker-compose.yml" ] || [ -f "docker-compose.yaml" ]; then
        log "Docker configuration verified"
    else
        error "No Dockerfile or docker-compose.yml found in repository"
        return 1
    fi

    # remove PAT from git config for security
    local current_remote
    current_remote=$(git remote get-url origin 2>/dev/null || echo "")
    if [[ "$current_remote" =~ @ ]]; then
        local clean_url
        clean_url=$(echo "$current_remote" | sed 's|://[^@]*@|://|')
        git remote set-url origin "$clean_url" 2>&1 | tee -a "$LOG_FILE"
        log "PAT removed from git configuration"
    fi

    return 0
}

# install docker on the remote server if not present
install_docker() {
    log "Installing Docker..."
    
    # check if Docker is already installed
    if ssh_execute "command -v docker" "Checking for Docker" &>/dev/null; then
        log "Docker already installed: $(ssh_execute 'docker --version' | tail -1)"
        return 0
    fi

    # detect operating system
    local distro
    distro=$(ssh_execute "grep -i '^ID=' /etc/os-release | cut -d= -f2 | tr -d '\"'" | tail -1)
    log "Detected OS: $distro"

    # install Docker based on OS type
    case "$distro" in
        ubuntu|debian)
            log "Installing Docker on Ubuntu/Debian..."
            ssh_execute "sudo apt-get update -y" "Updating packages" || return 1
            ssh_execute "sudo apt-get install -y docker.io" "Installing Docker" || return 1
            ;;
        centos|rhel|rocky|almalinux)
            log "Installing Docker on CentOS/RHEL..."
            ssh_execute "sudo yum install -y yum-utils" "Installing prerequisites" || return 1
            ssh_execute "sudo yum-config-manager --add-repo https://download.docker.com/linux/centos/docker-ce.repo" "Adding Docker repo" || return 1
            ssh_execute "sudo yum install -y docker-ce docker-ce-cli containerd.io" "Installing Docker" || return 1
            ;;
        *)
            error "Unsupported OS: $distro"
            return 1
            ;;
    esac

    # start and enable docker service
    ssh_execute "sudo systemctl start docker" "Starting Docker service" || return 1
    ssh_execute "sudo systemctl enable docker" "Enabling Docker service" || return 1
    
    log "Docker installed: $(ssh_execute 'docker --version' | tail -1)"
    return 0
}

# install Docker Compose on remote server
install_docker_compose() {
    log "Installing Docker Compose..."
    
    # check if docker compose is already installed
    if ssh_execute "docker compose version" "Checking Docker Compose plugin" &>/dev/null; then
        log "Docker Compose plugin already installed"
        return 0
    fi
    
    if ssh_execute "docker-compose --version" "Checking Docker Compose standalone" &>/dev/null; then
        log "Docker Compose already installed: $(ssh_execute 'docker-compose --version' | tail -1)"
        return 0
    fi

    # install docker compose
    log "Installing Docker Compose standalone..."
    ssh_execute "sudo curl -L \"https://github.com/docker/compose/releases/latest/download/docker-compose-\$(uname -s)-\$(uname -m)\" -o /usr/local/bin/docker-compose" "Downloading Docker Compose" || return 1
    ssh_execute "sudo chmod +x /usr/local/bin/docker-compose" "Setting permissions" || return 1
    
    log "Docker Compose installed: $(ssh_execute 'docker-compose --version' | tail -1)"
    return 0
}

# install Nginx on remote server
install_nginx() {
    log "Installing Nginx..."
    
    # check if Nginx is already installed
    if ssh_execute "command -v nginx" "Checking for Nginx" &>/dev/null; then
        log "Nginx already installed: $(ssh_execute 'nginx -v 2>&1' | tail -1)"
        return 0
    fi

    local distro
    distro=$(ssh_execute "grep -i '^ID=' /etc/os-release | cut -d= -f2 | tr -d '\"'" | tail -1)

    # install Nginx based on OS
    case "$distro" in
        ubuntu|debian)
            ssh_execute "sudo apt-get install -y nginx" "Installing Nginx" || return 1
            ;;
        centos|rhel|rocky|almalinux)
            ssh_execute "sudo yum install -y nginx" "Installing Nginx" || return 1
            ;;
        *)
            error "Unsupported OS: $distro"
            return 1
            ;;
    esac

    # start and enable Nginx service
    ssh_execute "sudo systemctl start nginx" "Starting Nginx" || return 1
    ssh_execute "sudo systemctl enable nginx" "Enabling Nginx" || return 1
    
    log "Nginx installed successfully"
    return 0
}

# Prepare remote server
prepare_remote_environment() {
    log "Preparing remote environment..."
    
    if ! install_docker; then
        error "Docker installation failed"
        return 1
    fi

    if ! install_docker_compose; then
        error "Docker Compose installation failed"
        return 1
    fi

    if ! install_nginx; then
        error "Nginx installation failed"
        return 1
    fi

    log "Remote environment prepared successfully"
    return 0
}

# copy application files to the remote server
transfer_application_files() {
    log "Transferring application files to remote server..."
    
    # create directory on remote server
    if ! ssh_execute "sudo mkdir -p $REMOTE_DEPLOY_DIR && sudo chown -R $SSH_USERNAME:$SSH_USERNAME $REMOTE_DEPLOY_DIR" "Creating deployment directory"; then
        error "Failed to create remote directory"
        return 1
    fi

    # copy files with rsync for efficiency
    log "Using rsync to transfer files..."
    log "Source: $LOCAL_CLONE_DIR/"
    log "Destination: $SSH_USERNAME@$SSH_SERVER_IP:$REMOTE_DEPLOY_DIR/"
    
    if rsync -avz -e "ssh -i $SSH_KEY_PATH -o StrictHostKeyChecking=no -o ConnectTimeout=10" \
        --exclude='.git' \
        --exclude='node_modules' \
        --exclude='__pycache__' \
        --exclude='.env' \
        --progress \
        "$LOCAL_CLONE_DIR/" \
        "$SSH_USERNAME@$SSH_SERVER_IP:$REMOTE_DEPLOY_DIR/" 2>&1 | tee -a "$LOG_FILE"; then
        log "Files transferred successfully"
    else
        error "File transfer failed"
        return 1
    fi

    # verify docker files were transferred
    if ssh_execute "[ -f '$REMOTE_DEPLOY_DIR/Dockerfile' ] || [ -f '$REMOTE_DEPLOY_DIR/docker-compose.yml' ] || [ -f '$REMOTE_DEPLOY_DIR/docker-compose.yaml' ]" "Verifying Docker files"; then
        log "Docker configuration files verified on remote server"
    else
        error "No Docker configuration found on remote server"
        return 1
    fi

    return 0
}

# stop any existing containers for the app
stop_existing_containers() {
    log "Stopping existing containers for $APP_NAME..."
    
    # stop and remove containers
    ssh_execute "sudo docker ps -q -f name=$APP_NAME | xargs -r sudo docker stop" "Stopping containers" || true
    ssh_execute "sudo docker ps -a -q -f name=$APP_NAME | xargs -r sudo docker rm -f" "Removing containers" || true
    
    log "Existing containers cleaned up"
}

# deploy the application using Docker
deploy_application() {
    log "Deploying application..."
    
    stop_existing_containers

    # check which deployment method to use (Docker Compose or Dockerfile)
    if ssh_execute "[ -f '$REMOTE_DEPLOY_DIR/docker-compose.yml' ] || [ -f '$REMOTE_DEPLOY_DIR/docker-compose.yaml' ]" "Checking for docker-compose"; then
        log "Using Docker Compose for deployment"
        if ssh_execute "cd $REMOTE_DEPLOY_DIR && sudo docker-compose up -d --build" "Starting services with Docker Compose"; then
            log "Docker Compose deployment successful"
        else
            error "Docker Compose deployment failed"
            return 1
        fi
    elif ssh_execute "[ -f '$REMOTE_DEPLOY_DIR/Dockerfile' ]" "Checking for Dockerfile"; then
        log "Using Dockerfile for deployment"
        if ssh_execute "cd $REMOTE_DEPLOY_DIR && sudo docker build -t $APP_NAME . && sudo docker run -d -p $APP_PORT:$APP_PORT --name ${APP_NAME}_container --restart unless-stopped $APP_NAME" "Building and running container"; then
            log "Docker deployment successful"
        else
            error "Docker deployment failed"
            return 1
        fi
    else
        error "No Docker configuration found for deployment"
        return 1
    fi

    # wait for containers to start up
    log "Waiting for containers to initialize..."
    sleep 10
    
    # verify containers are running
    if ssh_execute "sudo docker ps | grep -q $APP_NAME" "Checking running containers"; then
        log "Containers are running successfully"
        ssh_execute "sudo docker ps --format 'table {{.Names}}\t{{.Status}}\t{{.Ports}}' | grep $APP_NAME" "Container status"
    else
        error "No containers found running for $APP_NAME"
        return 1
    fi

    return 0
}

# set up Nginx as a reverse proxy
configure_nginx() {
    log "Configuring Nginx reverse proxy..."
    
    # nginx configuration template
    local nginx_config="
server {
    listen 80;
    server_name $SSH_SERVER_IP;
    
    location / {
        proxy_pass http://127.0.0.1:$APP_PORT;
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto \$scheme;
    }
    
    # Health check
    location /nginx-health {
        access_log off;
        return 200 'healthy\\n';
        add_header Content-Type text/plain;
    }
}"

    # create temporary file with configuration
    local temp_config="/tmp/${APP_NAME}.nginx.conf"
    echo "$nginx_config" > "$temp_config"

    # transfer configuration to server
    log "Transferring Nginx configuration to remote server..."
    if scp -i "$SSH_KEY_PATH" -o StrictHostKeyChecking=no "$temp_config" "$SSH_USERNAME@$SSH_SERVER_IP:/tmp/" 2>&1 | tee -a "$LOG_FILE"; then
        log "Nginx configuration transferred successfully"
        
        # install and activate configuration
        log "Installing Nginx configuration..."
        if ssh_execute "sudo mv /tmp/${APP_NAME}.nginx.conf /etc/nginx/sites-available/$APP_NAME" "Moving config to sites-available" && \
           ssh_execute "sudo ln -sf /etc/nginx/sites-available/$APP_NAME /etc/nginx/sites-enabled/" "Creating symlink in sites-enabled" && \
           ssh_execute "sudo nginx -t" "Testing Nginx configuration" && \
           ssh_execute "sudo systemctl reload nginx" "Reloading Nginx"; then
            log "Nginx configuration applied successfully"
        else
            error "Failed to apply Nginx configuration"
            rm -f "$temp_config"
            return 1
        fi
    else
        error "Failed to transfer Nginx configuration"
        rm -f "$temp_config"
        return 1
    fi
    
    rm -f "$temp_config"
    return 0
}

# test if deployment was successful
validate_deployment() {
    log "Validating deployment..."
    sleep 5

    # test if application is responding directly
    log "Testing application on port $APP_PORT..."
    local app_response
    app_response=$(ssh_execute "curl -s -o /dev/null -w '%{http_code}' http://localhost:$APP_PORT/ || echo '000'" "Testing application endpoint" | tail -1)
    
    log "Application direct response: HTTP $app_response"
    if [[ "$app_response" =~ ^[23] ]]; then
        log "Application responding directly (HTTP $app_response)"
    else
        warn "Application direct test returned HTTP $app_response"
    fi

    # test if Nginx proxy is working
    log "Testing through Nginx proxy..."
    local nginx_response
    nginx_response=$(ssh_execute "curl -s -o /dev/null -w '%{http_code}' http://localhost/ || echo '000'" "Testing Nginx proxy" | tail -1)
    
    log "Nginx proxy response: HTTP $nginx_response"
    if [[ "$nginx_response" =~ ^[23] ]]; then
        log "Nginx proxy working (HTTP $nginx_response)"
        log "Deployment successful! Access your application at: http://$SSH_SERVER_IP/"
    else
        error "Nginx proxy test failed (HTTP $nginx_response)"
        return 1
    fi

    # show final container status
    log "Final container status:"
    ssh_execute "sudo docker ps --format 'table {{.Names}}\t{{.Status}}\t{{.Ports}}' | grep $APP_NAME" "Container status"

    return 0
}

# remove all deployed resources
cleanup_deployment() {
    log "Starting cleanup process..."
    
    read -p "Are you sure you want to remove all deployed resources for $APP_NAME? (yes/no): " confirm
    if [[ "${confirm,,}" != "yes" ]]; then
        log "Cleanup cancelled"
        return 0
    fi

    log "Removing deployed resources..."
    
    # stop and remove containers
    ssh_execute "sudo docker ps -q -f name=$APP_NAME | xargs -r sudo docker stop" "Stopping containers" || true
    ssh_execute "sudo docker ps -a -q -f name=$APP_NAME | xargs -r sudo docker rm -f" "Removing containers" || true
    
    # remove docker images
    ssh_execute "sudo docker images -q $APP_NAME | xargs -r sudo docker rmi -f" "Removing images" || true
    
    # remove deployment directory
    ssh_execute "sudo rm -rf $REMOTE_DEPLOY_DIR" "Removing deployment directory" || true
    
    # remove Nginx configuration
    log "Performing enhanced Nginx cleanup..."
    ssh_execute "sudo rm -f /etc/nginx/sites-available/$APP_NAME /etc/nginx/sites-enabled/$APP_NAME" "Removing Nginx config symlinks" || true
    
    # restore default Nginx site if needed
    if ssh_execute "[ -f /etc/nginx/sites-available/default ] && [ ! -L /etc/nginx/sites-enabled/default ]" "Checking default site status"; then
        log "Re-enabling default Nginx site..."
        ssh_execute "sudo ln -sf /etc/nginx/sites-available/default /etc/nginx/sites-enabled/default" "Enabling default site" || true
    fi
    
    # test and reload Nginx
    if ssh_execute "sudo nginx -t" "Testing Nginx configuration"; then
        ssh_execute "sudo systemctl reload nginx" "Reloading Nginx" || true
        log "Nginx configuration reloaded successfully"
    else
        error "Nginx configuration test failed, attempting to restore default config"
        # restore default configuration if test fails
        ssh_execute "sudo cp /etc/nginx/sites-available/default /etc/nginx/sites-available/default.backup 2>/dev/null || true" "Backup default config" || true
        ssh_execute "sudo systemctl restart nginx" "Restarting Nginx" || true
    fi
    
    log "Cleanup completed successfully"
}

# handle command line arguments
parse_arguments() {
    case "${1:-}" in
        --cleanup|-c)
            log "Cleanup mode activated"
            read -p "Enter application name: " APP_NAME
            read -p "Enter SSH username: " SSH_USERNAME
            read -p "Enter server IP: " SSH_SERVER_IP
            read -p "Enter SSH key path: " SSH_KEY_PATH
            SSH_KEY_PATH=$(eval echo "$SSH_KEY_PATH")
            REMOTE_DEPLOY_DIR="/opt/${APP_NAME}"
            
            if test_ssh_connectivity; then
                cleanup_deployment
            else
                error "Cannot connect to server for cleanup"
                exit 1
            fi
            exit 0
            ;;
        --help|-h)
            echo "Usage: $0 [OPTIONS]"
            echo "Options:"
            echo "  --cleanup, -c    Remove deployed application"
            echo "  --help, -h       Show this help message"
            echo ""
            echo "Without options: Run interactive deployment"
            exit 0
            ;;
        *)
            # normal deployment mode
            ;;
    esac
}

# Main function
main() {
    log "==================================================================="
    log "Starting Docker deployment process..."
    log "Log file: $LOG_FILE"
    log "==================================================================="
    
    # Step-by-step deployment process
    parse_arguments "$@"
    collect_user_input
    test_ssh_connectivity
    clone_or_update_repo
    prepare_remote_environment
    transfer_application_files
    deploy_application
    configure_nginx
    validate_deployment
    
    log "==================================================================="
    log "Deployment completed successfully!"
    log "Application URL: http://$SSH_SERVER_IP/"
    log "Log file: $LOG_FILE"
    log "==================================================================="
}

# start the script
main "$@"