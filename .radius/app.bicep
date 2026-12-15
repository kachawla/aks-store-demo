extension radius

param environment string

@secure()
param mongoDbPassword string

resource aksStoreDemoApp 'Radius.Core/applications@2025-08-01-preview' = {
  name: 'aks-store-demo'
  properties: {
    environment: environment
  }
}

// order-service and makeline-service connect to RabbitMQ over AMQP.
resource rabbitMqQueue 'Radius.Messaging/rabbitMQ@2025-08-01-preview' = {
  name: 'rabbitmq'
  properties: {
    environment: environment
    application: aksStoreDemoApp.id
    codeReference: 'src/order-service/plugins/messagequeue.js#L26'
    queue: 'orders'
  }
}

resource mongoDbCredentials 'Radius.Security/secrets@2025-08-01-preview' = {
  name: 'documentdb-mongodb-credentials'
  properties: {
    environment: environment
    application: aksStoreDemoApp.id
    codeReference: 'src/makeline-service/mongodb.go#L149'
    data: {
      password: {
        value: mongoDbPassword
      }
    }
  }
}

// makeline-service stores completed orders in a MongoDB-compatible database.
resource mongoDb 'Radius.Data/mongoDatabases@2025-08-01-preview' = {
  name: 'documentdb'
  properties: {
    environment: environment
    application: aksStoreDemoApp.id
    codeReference: 'src/makeline-service/mongodb.go#L149'
    database: 'orderdb'
  }
  dependsOn: [
    mongoDbCredentials
  ]
}

resource orderImage 'Radius.Compute/containerImages@2025-08-01-preview' = {
  name: 'order-service-image'
  properties: {
    environment: environment
    application: aksStoreDemoApp.id
    codeReference: 'src/order-service/Dockerfile#L1'
    build: {
      source: 'git::https://github.com/kachawla/aks-store-demo.git//src/order-service?ref=15755ec3d15344216a9b124a058a9dc677ee6eac'
    }
  }
}

// The store-front and store-admin images proxy to http://order-service:3000,
// so the resource name and container key produce that Service name.
resource orderContainer 'Radius.Compute/containers@2025-08-01-preview' = {
  name: 'order'
  properties: {
    environment: environment
    application: aksStoreDemoApp.id
    codeReference: 'src/order-service/app.js#L6'
    containers: {
      service: {
        image: orderImage.properties.imageReference
        ports: {
          http: {
            containerPort: 3000
          }
        }
      }
    }
  }
  dependsOn: [
    rabbitMqQueue
  ]
}

resource makelineImage 'Radius.Compute/containerImages@2025-08-01-preview' = {
  name: 'makeline-service-image'
  properties: {
    environment: environment
    application: aksStoreDemoApp.id
    codeReference: 'src/makeline-service/Dockerfile#L1'
    build: {
      source: 'git::https://github.com/kachawla/aks-store-demo.git//src/makeline-service?ref=15755ec3d15344216a9b124a058a9dc677ee6eac'
    }
  }
}

// store-admin proxies to http://makeline-service:3001.
resource makelineContainer 'Radius.Compute/containers@2025-08-01-preview' = {
  name: 'makeline'
  properties: {
    environment: environment
    application: aksStoreDemoApp.id
    codeReference: 'src/makeline-service/main.go#L21'
    containers: {
      service: {
        image: makelineImage.properties.imageReference
        ports: {
          http: {
            containerPort: 3001
          }
        }
      }
    }
  }
  dependsOn: [
    rabbitMqQueue
    mongoDb
  ]
}

resource productImage 'Radius.Compute/containerImages@2025-08-01-preview' = {
  name: 'product-service-image'
  properties: {
    environment: environment
    application: aksStoreDemoApp.id
    codeReference: 'src/product-service/Dockerfile#L1'
    build: {
      source: 'git::https://github.com/kachawla/aks-store-demo.git//src/product-service?ref=15755ec3d15344216a9b124a058a9dc677ee6eac'
    }
  }
}

// store-front and store-admin proxy to http://product-service:3002.
resource productContainer 'Radius.Compute/containers@2025-08-01-preview' = {
  name: 'product'
  properties: {
    environment: environment
    application: aksStoreDemoApp.id
    codeReference: 'src/product-service/src/main.rs#L5'
    containers: {
      service: {
        image: productImage.properties.imageReference
        ports: {
          http: {
            containerPort: 3002
          }
        }
      }
    }
  }
}

resource storeFrontImage 'Radius.Compute/containerImages@2025-08-01-preview' = {
  name: 'store-front-image'
  properties: {
    environment: environment
    application: aksStoreDemoApp.id
    codeReference: 'src/store-front/Dockerfile#L1'
    build: {
      source: 'git::https://github.com/kachawla/aks-store-demo.git//src/store-front?ref=15755ec3d15344216a9b124a058a9dc677ee6eac'
    }
  }
}

resource storeFrontContainer 'Radius.Compute/containers@2025-08-01-preview' = {
  name: 'store-front'
  properties: {
    environment: environment
    application: aksStoreDemoApp.id
    codeReference: 'src/store-front/src/main.ts#L8'
    containers: {
      storeFront: {
        image: storeFrontImage.properties.imageReference
        ports: {
          http: {
            containerPort: 8080
          }
        }
      }
    }
  }
  dependsOn: [
    orderContainer
    productContainer
  ]
}

resource storeAdminImage 'Radius.Compute/containerImages@2025-08-01-preview' = {
  name: 'store-admin-image'
  properties: {
    environment: environment
    application: aksStoreDemoApp.id
    codeReference: 'src/store-admin/Dockerfile#L1'
    build: {
      source: 'git::https://github.com/kachawla/aks-store-demo.git//src/store-admin?ref=15755ec3d15344216a9b124a058a9dc677ee6eac'
    }
  }
}

resource storeAdminContainer 'Radius.Compute/containers@2025-08-01-preview' = {
  name: 'store-admin'
  properties: {
    environment: environment
    application: aksStoreDemoApp.id
    codeReference: 'src/store-admin/src/main.ts#L8'
    containers: {
      storeAdmin: {
        image: storeAdminImage.properties.imageReference
        ports: {
          http: {
            containerPort: 8081
          }
        }
      }
    }
  }
  dependsOn: [
    orderContainer
    productContainer
    makelineContainer
  ]
}

// The ingress quickstart exposes store-front at the root path.
resource storeFrontRoute 'Radius.Compute/routes@2025-08-01-preview' = {
  name: 'store-front-route'
  properties: {
    environment: environment
    application: aksStoreDemoApp.id
    codeReference: 'aks-store-ingress-quickstart.yaml#L300'
    kind: 'HTTP'
    rules: [
      {
        matches: [
          {
            httpPath: '/'
          }
        ]
        destinationContainer: {
          resourceId: storeFrontContainer.id
          containerName: 'storeFront'
          containerPort: 8080
        }
      }
    ]
  }
}
