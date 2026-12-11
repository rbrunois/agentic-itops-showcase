using './main.bicep'

param location = readEnvironmentVariable('LAB_LOCATION')
param presenterCidr = readEnvironmentVariable('LAB_PRESENTER_CIDR')
param operatorObjectId = readEnvironmentVariable('LAB_OPERATOR_OBJECT_ID')
param generation = readEnvironmentVariable('LAB_GENERATION')
param labId = readEnvironmentVariable('LAB_ID')
param ownerTag = readEnvironmentVariable('LAB_OWNER')
param labDnsZone = readEnvironmentVariable('LAB_DNS_ZONE')
param adminPassword = readEnvironmentVariable('LAB_JUMPBOX_PASSWORD')
param windowsImageVersion = readEnvironmentVariable('LAB_WINDOWS_IMAGE_VERSION')
param rhelImageVersion = readEnvironmentVariable('LAB_RHEL_IMAGE_VERSION')
param aapSshPublicKey = readEnvironmentVariable('LAB_AAP_SSH_PUBLIC_KEY')
param aapSshPrivateKey = readEnvironmentVariable('LAB_AAP_SSH_PRIVATE_KEY', '')
