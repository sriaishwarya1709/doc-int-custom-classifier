targetScope = 'resourceGroup'

@description('Azure region supporting Document Intelligence S0.')
param location string = resourceGroup().location

@description('Lowercase letters, digits, and hyphens. Used in the resource names.')
@minLength(3)
@maxLength(24)
param namePrefix string = 'mortgage-demo'

@description('Private container for synthetic classifier training documents.')
param containerName string = 'training'

@description('Object ID of the signed-in operator. Empty skips operator RBAC assignments.')
param operatorPrincipalId string = ''

param tags object = {
  application: 'mortgage-classifier-demo'
  dataClassification: 'synthetic-only'
}

var suffix = uniqueString(subscription().subscriptionId, resourceGroup().id, namePrefix)
var documentIntelligenceName = '${namePrefix}-di-${suffix}'
var generatedStorageName = 'mortgage${suffix}'

resource documentIntelligence 'Microsoft.CognitiveServices/accounts@2024-10-01' = {
  name: documentIntelligenceName
  location: location
  kind: 'FormRecognizer'
  sku: {
    name: 'S0'
  }
  tags: tags
  properties: {
    customSubDomainName: documentIntelligenceName
    publicNetworkAccess: 'Enabled'
    disableLocalAuth: true
  }
}

resource trainingStorage 'Microsoft.Storage/storageAccounts@2023-05-01' = {
  name: generatedStorageName
  location: location
  kind: 'StorageV2'
  sku: {
    name: 'Standard_LRS'
  }
  // User-approved policy exclusion for this synthetic-only training account.
  tags: union(tags, {
    SecurityControl: 'Ignore'
  })
  properties: {
    accessTier: 'Hot'
    minimumTlsVersion: 'TLS1_2'
    supportsHttpsTrafficOnly: true
    allowBlobPublicAccess: false
    allowSharedKeyAccess: false
    publicNetworkAccess: 'Enabled'
    encryption: {
      keySource: 'Microsoft.Storage'
      services: {
        blob: {
          enabled: true
          keyType: 'Account'
        }
      }
    }
  }
}

resource blobService 'Microsoft.Storage/storageAccounts/blobServices@2023-05-01' = {
  parent: trainingStorage
  name: 'default'
  properties: {
    deleteRetentionPolicy: {
      enabled: true
      days: 7
    }
  }
}

resource trainingContainer 'Microsoft.Storage/storageAccounts/blobServices/containers@2023-05-01' = {
  parent: blobService
  name: containerName
  properties: {
    publicAccess: 'None'
  }
}

resource operatorClassifierAccess 'Microsoft.Authorization/roleAssignments@2022-04-01' = if (!empty(operatorPrincipalId)) {
  name: guid(documentIntelligence.id, operatorPrincipalId, 'cognitive-services-user')
  scope: documentIntelligence
  properties: {
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', 'a97b65f3-24c7-4388-baec-2e87135dc908')
    principalId: operatorPrincipalId
    principalType: 'User'
  }
}

// Account scope permits both blob upload and generation of user-delegation SAS.
resource operatorTrainingAccess 'Microsoft.Authorization/roleAssignments@2022-04-01' = if (!empty(operatorPrincipalId)) {
  name: guid(trainingStorage.id, operatorPrincipalId, 'storage-blob-data-contributor')
  scope: trainingStorage
  properties: {
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', 'ba92f5b4-2d11-453d-a403-e96b0029c9fe')
    principalId: operatorPrincipalId
    principalType: 'User'
  }
}

// Keys and SAS tokens are deliberately not deployment outputs.
output documentIntelligenceName string = documentIntelligence.name
output documentIntelligenceEndpoint string = documentIntelligence.properties.endpoint
output storageAccountName string = trainingStorage.name
output trainingContainerName string = trainingContainer.name
output trainingContainerUrl string = '${trainingStorage.properties.primaryEndpoints.blob}${trainingContainer.name}'
