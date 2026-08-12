terraform {
  required_version = ">= 1.5.0"
  required_providers {
    google = {
      source  = "hashicorp/google"
      version = "~> 5.0"
    }
  }
}

variable "gcp_project_id" {
  description = "Your GCP project ID"
  type        = string
  sensitive   = true
}

variable "gcp_region" {
  description = "GCP region"
  type        = string
  default     = "us-west1"
}

variable "gcp_zone" {
  description = "GCP zone"
  type        = string
  default     = "us-west1-b"
}

variable "machine_type" {
  description = "VM machine type. g2-standard-4 gives you an L4 GPU for faster inference; e2-standard-4 is CPU-only and cheaper if you're OK with slower summarization."
  type        = string
  default     = "e2-standard-4"
}

variable "use_gpu" {
  description = "Attach an NVIDIA L4 GPU (needs a GPU-capable machine_type like g2-standard-4 and a quota increase in most projects)."
  type        = bool
  default     = false
}

variable "gemma_model" {
  description = "Ollama model tag to pull on first boot"
  type        = string
  # 4b: on a CPU-only e2-standard-4, 9b took minutes per meeting-length
  # transcript (timeouts); 4b summarizes a 6-minute meeting in ~40 s warm.
  default     = "gemma3:4b"
}

variable "tailscale_auth_key" {
  description = "Tailscale auth key (generate an ephemeral, reusable key at https://login.tailscale.com/admin/settings/keys). Never commit this."
  type        = string
  sensitive   = true
}

variable "disk_size_gb" {
  description = "Boot disk size — Gemma models + Ollama cache need headroom"
  type        = number
  default     = 100
}

provider "google" {
  project = var.gcp_project_id
  region  = var.gcp_region
  zone    = var.gcp_zone
}
resource "google_compute_router" "nat_router" {
  name    = "private-notetaker-router"
  network = google_compute_network.private_notetaker.id
  region  = var.gcp_region
}

resource "google_compute_router_nat" "nat" {
  name                               = "private-notetaker-nat"
  router                             = google_compute_router.nat_router.name
  region                             = var.gcp_region
  nat_ip_allocate_option             = "AUTO_ONLY"
  source_subnetwork_ip_ranges_to_nat = "ALL_SUBNETWORKS_ALL_IP_RANGES"
}
resource "google_compute_network" "private_notetaker" {
  name                    = "private-notetaker-net"
  auto_create_subnetworks = true
}

# No firewall rule opens inbound access from the public internet to the app port.
# The VM is reached only over the Tailscale mesh. We keep IAP-tunneled SSH for admin access.
resource "google_compute_firewall" "allow_iap_ssh" {
  name    = "allow-iap-ssh"
  network = google_compute_network.private_notetaker.name

  allow {
    protocol = "tcp"
    ports    = ["22"]
  }

  # IAP's fixed source range — SSH only works through `gcloud compute ssh --tunnel-through-iap`,
  # never from a public IP.
  source_ranges = ["35.235.240.0/20"]
}

resource "google_compute_instance" "summarizer_vm" {
  name         = "private-notetaker-summarizer"
  machine_type = var.machine_type
  zone         = var.gcp_zone

  boot_disk {
    initialize_params {
      image = "debian-cloud/debian-12"
      size  = var.disk_size_gb
      type  = "pd-ssd"
    }
  }

  network_interface {
    network = google_compute_network.private_notetaker.name
    # No access_config block => no public IP assigned to this instance.
  }

  dynamic "guest_accelerator" {
    for_each = var.use_gpu ? [1] : []
    content {
      type  = "nvidia-l4"
      count = 1
    }
  }

  scheduling {
    on_host_maintenance = var.use_gpu ? "TERMINATE" : "MIGRATE"
    automatic_restart   = true
  }

  metadata = {
    tailscale-auth-key = var.tailscale_auth_key
    gemma-model        = var.gemma_model
  }

  metadata_startup_script = file("${path.module}/cloud-init.yaml")

  tags = ["private-notetaker"]
}

output "vm_name" {
  value = google_compute_instance.summarizer_vm.name
}

output "ssh_command" {
  value       = "gcloud compute ssh ${google_compute_instance.summarizer_vm.name} --zone ${var.gcp_zone} --tunnel-through-iap"
  description = "Use this to SSH in for debugging — there is no public IP."
}
