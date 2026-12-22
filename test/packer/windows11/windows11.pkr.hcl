# Hyper-V test VM: installs tiny11 from its answer file, then lets the first sign-in
# run install.cmd, as on a new PC, and waits for the whole setup to finish.
#
#   scripts\Initialize-HyperVHost.ps1  once: Hyper-V, Packer and its plugins, Vagrant, oscdimg
#   .\New-Tiny11TestIso.ps1             iso\tiny11-install.iso (the USB drive's) + test VM settings
#   packer build .                      from this folder, in an administrator console
#   vagrant up                          disposable copies of the VM, to run the System tests
#   scripts\Invoke-VmTest.ps1           all of the above but the first, in one command
#
# See README.md.

packer {
  required_version = ">= 1.10.0"
  required_plugins {
    hyperv = {
      source  = "github.com/hashicorp/hyperv"
      version = ">= 1.1.4"
    }
    vagrant = {
      source  = "github.com/hashicorp/vagrant"
      version = ">= 1.1.5"
    }
  }
}

variable "iso_path" {
  type        = string
  default     = "iso/tiny11-test.iso"
  description = "ISO made by New-Tiny11TestIso.ps1, relative to this folder or absolute."
}

variable "vm_name" {
  type    = string
  default = "tiny11-serardlab"
}

variable "cpus" {
  type    = number
  default = 4
}

variable "memory" {
  type        = number
  default     = 8192
  description = "Memory in MB."
}

variable "disk_size" {
  type        = number
  default     = 131072
  description = "Disk size in MB (dynamic VHDX: only what is written takes space). Visual Studio and the other apps need room."
}

variable "switch_name" {
  type        = string
  default     = "Default Switch"
  description = "Hyper-V virtual switch: the Default Switch gives DHCP and Internet access through NAT."
}

variable "winrm_username" {
  type        = string
  default     = "packer"
  description = "Account created by the answer file: same as -UserName of New-Tiny11TestIso.ps1."
}

variable "winrm_password" {
  type        = string
  default     = "packer"
  sensitive   = true
  description = "Same as -Password of New-Tiny11TestIso.ps1."
}

variable "headless" {
  type        = bool
  default     = false
  description = "false: Packer opens the VM console (vmconnect), to watch the setup and enter the GitHub CLI code."
}

variable "install_timeout" {
  type        = string
  default     = "8h"
  description = "How long to wait for install.cmd and the bootstrap, Windows updates included."
}

variable "install_retries" {
  type        = number
  default     = 60
  description = "Reconnections allowed while waiting: each reboot for Windows updates drops WinRM."
}

variable "keep_vm" {
  type        = bool
  default     = true
  description = "Keeps the VM in Hyper-V after the build, to look at the result. Delete it by hand before the next build."
}

variable "output_directory" {
  type        = string
  default     = "output"
  description = "Where the VM is exported at the end, for the Vagrant box. Removed once the box is made."
}

variable "box_path" {
  type        = string
  default     = "box/tiny11-serardlab.box"
  description = "Vagrant box made from the exported VM, relative to this folder: the box of the Vagrantfile."
}

locals {
  iso_path = abspath(startswith(var.iso_path, "/") || can(regex("^[A-Za-z]:", var.iso_path)) ? var.iso_path : "${path.root}/${var.iso_path}")
}

source "hyperv-iso" "tiny11" {
  vm_name               = var.vm_name
  iso_url               = local.iso_path
  iso_checksum          = "none"
  generation            = 2
  enable_secure_boot    = true
  secure_boot_template  = "MicrosoftWindows"
  enable_tpm            = true
  cpus                  = var.cpus
  memory                = var.memory
  enable_dynamic_memory = false
  disk_size             = var.disk_size
  switch_name           = var.switch_name
  guest_additions_mode  = "disable"
  headless              = var.headless

  # "Press any key to boot from CD or DVD": pressed at the first boot only, so that the
  # VM boots from its disk after Setup's reboot
  boot_wait    = "1s"
  boot_command = ["<spacebar><wait1s><spacebar><wait1s><spacebar><wait1s><spacebar>"]

  # WinRM is enabled by the first sign-in command of the answer file, after Windows
  # Setup and OOBE
  communicator   = "winrm"
  winrm_username = var.winrm_username
  winrm_password = var.winrm_password
  winrm_timeout  = "2h"
  winrm_use_ssl  = false
  winrm_insecure = true

  shutdown_command = "shutdown /s /t 10 /f /d p:4:1 /c \"Packer shutdown\""
  shutdown_timeout = "30m"

  keep_registered  = var.keep_vm
  skip_export      = false
  skip_compaction  = false
  output_directory = "${path.root}/${var.output_directory}"
}

build {
  sources = ["source.hyperv-iso.tiny11"]

  # The tiny11 answer file and Copy-InstallerToUsb.ps1's first sign-in command
  provisioner "powershell" {
    script = "${path.root}/provision/Test-Tiny11Unattend.ps1"
  }

  # install.cmd, then the bootstrap: Windows updates with reboots, apps, settings
  provisioner "powershell" {
    script      = "${path.root}/provision/Wait-Bootstrap.ps1"
    max_retries = var.install_retries
    timeout     = var.install_timeout
  }

  # The exported VM as a Vagrant box for Hyper-V (see the Vagrantfile); left out with
  # packer build -except=box .
  post-processor "vagrant" {
    name                = "box"
    output              = "${path.root}/${var.box_path}"
    compression_level   = 1
    keep_input_artifact = false
  }
}
