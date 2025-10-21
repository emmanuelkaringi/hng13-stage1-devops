# Docker Deployment Automation Script

This is a production-ready bash script for automating Docker application deployments. This script handles everything from cloning your code to configuring Nginx reverse proxy, making deployment simple and consistent.

It is part of [HNG 13 internship](https://hng.tech/internship) DevOps track (Stage 1).

## Features
- Secure SSH Deployment: Automated server connectivity with key-based authentication
- Git Integration: Automatic cloning and updating of repositories
- Docker Setup: Installs Docker and Docker Compose if missing
- Nginx Reverse Proxy: Automatic web server configuration
- Comprehensive Logging: Detailed logs for troubleshooting
- Cleanup Utility: Complete removal of deployed applications
- Validation & Testing: Comprehensive deployment validation

## Prerequisites
**Local Machine Requirements**
- Bash shell
- Git
- SSH client
- rsync

**Server Requirements**
- Linux server (Ubuntu, Debian, CentOS, RHEL, Rocky Linux, AlmaLinux)
- SSH access with key authentication
- sudo privileges for the SSH user

## Installation
1. Clone the repository:

    `https://github.com/emmanuelkaringi/hng13-stage1-devops`

2. CD into the cloned repository and make the script executable

    ```sh
    cd hng13-stage1-devops
    chmod +x deploy.sh
    ```

3. Prepare your SSH Key:

    `chmod 600 /path/to/your/ssh-key.pem`

## Usage
1. **Basic Deployment**

    `./deploy.sh`

The script will guide you through an interactive setup process.

2. **Cleanup Deployment**

    `./deploy.sh --cleanup`

Removes all deployed resources for an application.

3. **Help**

    `./deploy.sh --help`

## Configuration
**Required Information**

When running the script, you'll need to provide:
1. Git Repository URL: Your application's Git repository
2. Personal Access Token: For private repositories
3. Branch Name: Deployment branch (default: main)
4. SSH Credentials: Username, server IP, and SSH key path
5. Application Port: Port your app runs on inside Docker

**Example Input Session**
```sh
Enter Git Repository URL: https://github.com/your-org/your-app.git
Enter Personal Access Token: [hidden]
Enter branch name [main]: develop
Enter SSH username: ubuntu
Enter server IP/hostname: 192.168.1.100
Enter SSH key path: ~/.ssh/server-key.pem
Enter application port: 5000
```
## How It Works
**Deployment Process**
1. Code Acquisition: Clones/updates your Git repository
2. Server Connection: Establishes secure SSH connection
3. Environment Setup: Installs Docker, Docker Compose, and Nginx
4. File Transfer: Syncs application files to server
5. Application Deployment: Builds and runs Docker containers
6. Proxy Configuration: Sets up Nginx reverse proxy
7. Validation: Tests the deployment

## Supported Deployment Methods
- Docker Compose: Uses docker-compose.yml
- Dockerfile: Builds and runs from Dockerfile

## Cleanup Process
**The cleanup function removes:**
1. Running Docker containers
2. Docker images
3. Application files from server
4. Nginx configuration


## Best Practices
**Repository Structure**

Your repository should include:
1. `Dockerfile` OR `docker-compose.yml`
2. All application source code
3. Proper `.dockerignore` file

SSH Key Security
1. Use dedicated deployment keys
2. Set proper permissions (600)
3. Consider using SSH agents

Application Considerations
1. Expose the correct port in Docker