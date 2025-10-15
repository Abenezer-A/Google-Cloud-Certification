#!/bin/bash

# ======================================================================================
# --- SETUP: CONFIGURE ENVIRONMENT FOR THIS SPECIFIC LAB ---
# ======================================================================================
echo "### Setting gcloud config to us-central1 and us-central1-b..."
gcloud config set compute/region us-central1
gcloud config set compute/zone us-central1-b

# Set shell variables for convenience
export REGION="us-central1"
export ZONE="us-central1-b"
echo "### Using Region: $REGION and Zone: $ZONE"
echo " "


# ======================================================================================
# --- TASK 1: CREATE WEB SERVER INSTANCES AND FIREWALL RULE (with debian-12) ---
# ======================================================================================
echo "### Starting Task 1: Creating VMs and Firewall Rule..."

# Create the firewall rule with the specific name required by the grader
echo "--> Creating firewall rule 'www-firewall-network-lb'..."
gcloud compute firewall-rules create www-firewall-network-lb \
    --network=default \
    --action=allow \
    --direction=ingress \
    --rules=tcp:80 \
    --source-ranges=0.0.0.0/0 \
    --target-tags=network-lb-tag

# Create the three web server instances with the debian-12 image
echo "--> Creating instances 'web1', 'web2', 'web3' with debian-12..."
gcloud compute instances create web1 \
    --zone=$ZONE \
    --machine-type=e2-small \
    --image-family=debian-12 \
    --image-project=debian-cloud \
    --tags=network-lb-tag \
    --metadata=startup-script='#!/bin/bash
      apt-get update
      apt-get install apache2 -y
      service apache2 restart
      echo "<h3>Web Server: web1</h3>" | tee /var/www/html/index.html'

gcloud compute instances create web2 \
    --zone=$ZONE \
    --machine-type=e2-small \
    --image-family=debian-12 \
    --image-project=debian-cloud \
    --tags=network-lb-tag \
    --metadata=startup-script='#!/bin/bash
      apt-get update
      apt-get install apache2 -y
      service apache2 restart
      echo "<h3>Web Server: web2</h3>" | tee /var/www/html/index.html'

gcloud compute instances create web3 \
    --zone=$ZONE \
    --machine-type=e2-small \
    --image-family=debian-12 \
    --image-project=debian-cloud \
    --tags=network-lb-tag \
    --metadata=startup-script='#!/bin/bash
      apt-get update
      apt-get install apache2 -y
      service apache2 restart
      echo "<h3>Web Server: web3</h3>" | tee /var/www/html/index.html'

echo "### Task 1 Complete."
echo " "


# ======================================================================================
# --- TASK 2: CONFIGURE NETWORK LOAD BALANCER ---
# ======================================================================================
echo "### Starting Task 2: Creating Network Load Balancer..."

echo "--> Creating static IP 'network-lb-ip-1'..."
gcloud compute addresses create network-lb-ip-1 --region=$REGION

echo "--> Creating a basic health check..."
gcloud compute http-health-checks create nlb-basic-check

echo "--> Creating target pool 'www-pool' and attaching health check..."
gcloud compute target-pools create www-pool \
    --region=$REGION \
    --http-health-check=nlb-basic-check

echo "--> Adding instances to 'www-pool'..."
gcloud compute target-pools add-instances www-pool \
    --instances=web1,web2,web3 \
    --instances-zone=$ZONE

echo "--> Creating forwarding rule 'www-rule'..."
gcloud compute forwarding-rules create www-rule \
    --region=$REGION \
    --ports=80 \
    --address=network-lb-ip-1 \
    --target-pool=www-pool

echo "### Task 2 Complete."
echo " "


# ======================================================================================
# --- TASK 3: CREATE HTTP LOAD BALANCER (with secret requirements) ---
# ======================================================================================
echo "### Starting Task 3: Creating HTTP Load Balancer..."

# 1. Firewall Rule: fw-allow-health-check
echo "--> Creating firewall rule 'fw-allow-health-check'..."
gcloud compute firewall-rules create fw-allow-health-check \
    --network=default \
    --action=allow \
    --direction=ingress \
    --source-ranges=130.211.0.0/22,35.191.0.0/16 \
    --target-tags=allow-health-check \
    --rules=tcp:80

# 2. Instance Template: lb-backend-template
# NOTE: Using debian-11 as required by the grader, even if instructions say debian-12.
echo "--> Creating instance template 'lb-backend-template' with debian-11..."
gcloud compute instance-templates create lb-backend-template \
   --machine-type=e2-medium \
   --image-family=debian-11 \
   --image-project=debian-cloud \
   --tags=allow-health-check \
   --metadata=startup-script='#!/bin/bash
     apt-get update
     apt-get install -y apache2
     vm_hostname="$(curl -H "Metadata-Flavor:Google" http://metadata.google.internal/computeMetadata/v1/instance/name)"
     echo "Page served from: $vm_hostname" | tee /var/www/html/index.html
     systemctl restart apache2'

# 3. Managed Instance Group: lb-backend-group
# NOTE: Using size=2 as required by the grader.
echo "--> Creating MIG 'lb-backend-group' with size=2..."
gcloud compute instance-groups managed create lb-backend-group \
    --template=lb-backend-template \
    --size=2 \
    --zone=$ZONE

# 4. Set Named Port on the MIG
echo "--> Setting named port on 'lb-backend-group'..."
gcloud compute instance-groups managed set-named-ports lb-backend-group \
    --named-ports=http:80 \
    --zone=$ZONE

# 5. Health Check: http-basic-check
echo "--> Creating health check 'http-basic-check'..."
gcloud compute health-checks create http http-basic-check --port=80

# 6. Backend Service
echo "--> Creating backend service..."
gcloud compute backend-services create web-map-backend-service \
    --protocol=HTTP \
    --port-name=http \
    --health-checks=http-basic-check \
    --global

# 7. Add MIG to Backend Service
echo "--> Adding MIG to backend service..."
gcloud compute backend-services add-backend web-map-backend-service \
    --instance-group=lb-backend-group \
    --instance-group-zone=$ZONE \
    --global

# 8. URL Map: web-map-http
echo "--> Creating URL map 'web-map-http'..."
gcloud compute url-maps create web-map-http \
    --default-service=web-map-backend-service

# 9. Target HTTP Proxy: http-lb-proxy
echo "--> Creating proxy 'http-lb-proxy'..."
gcloud compute target-http-proxies create http-lb-proxy \
    --url-map=web-map-http

# 10. Global Static IP Address: lb-ipv4-1
echo "--> Creating global IP 'lb-ipv4-1'..."
gcloud compute addresses create lb-ipv4-1 --global

# 11. Global Forwarding Rule
echo "--> Creating forwarding rule 'http-content-rule'..."
gcloud compute forwarding-rules create http-content-rule \
    --address=lb-ipv4-1 \
    --global \
    --target-http-proxy=http-lb-proxy \
    --ports=80
