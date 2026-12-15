extension radius

param environment string

@secure()
param mongoDbPassword string

@secure()
param rabbitMqPassword string

@secure()
param registryUsername string

@secure()
param registryPassword string

var rabbitMqUsername = 'myadmin'

resource aksStoreDemoApp 'Radius.Core/applications@2025-08-01-preview' = {
  name: 'aks-store-demo'
  properties: {
    environment: environment
  }
}

// Do not change this name. The deploy workflow configures the containerImages Recipe to read it.
resource registryCreds 'Radius.Security/secrets@2025-08-01-preview' = {
  name: 'radius-ghcr-registry-creds'
  properties: {
    environment: environment
    application: aksStoreDemoApp.id
    codeReference: '.radius/app.bicep'
    data: {
      username: {
        value: registryUsername
      }
      password: {
        value: registryPassword
      }
    }
  }
}

// The broker password. The AWS Recipe reads its password key.
resource rabbitMqCredentials 'Radius.Security/secrets@2025-08-01-preview' = {
  name: 'rabbitmq-credentials'
  properties: {
    environment: environment
    application: aksStoreDemoApp.id
    codeReference: 'src/order-service/plugins/messagequeue.js#L30'
    data: {
      password: {
        value: rabbitMqPassword
      }
    }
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
    username: rabbitMqUsername
    password: rabbitMqCredentials.id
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
      platforms: [
        'linux/amd64'
      ]
    }
  }
  dependsOn: [
    registryCreds
  ]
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
        env: {
          ORDER_QUEUE_HOSTNAME: {
            value: rabbitMqQueue.properties.host
          }
          ORDER_QUEUE_PORT: {
            value: string(rabbitMqQueue.properties.port)
          }
          ORDER_QUEUE_USERNAME: {
            value: rabbitMqUsername
          }
          ORDER_QUEUE_PASSWORD: {
            valueFrom: {
              secretKeyRef: {
                secretName: rabbitMqCredentials.name
                key: 'password'
              }
            }
          }
          ORDER_QUEUE_NAME: {
            value: rabbitMqQueue.properties.queue
          }
          FASTIFY_ADDRESS: {
            value: '0.0.0.0'
          }
        }
        readinessProbe: {
          httpGet: {
            path: '/health'
            port: 3000
          }
          failureThreshold: 3
          initialDelaySeconds: 3
          periodSeconds: 5
        }
        livenessProbe: {
          httpGet: {
            path: '/health'
            port: 3000
          }
          failureThreshold: 5
          initialDelaySeconds: 3
          periodSeconds: 3
        }
      }
    }
  }
}

resource makelineImage 'Radius.Compute/containerImages@2025-08-01-preview' = {
  name: 'makeline-service-image'
  properties: {
    environment: environment
    application: aksStoreDemoApp.id
    codeReference: 'src/makeline-service/Dockerfile#L1'
    build: {
      source: 'git::https://github.com/kachawla/aks-store-demo.git//src/makeline-service?ref=15755ec3d15344216a9b124a058a9dc677ee6eac'
      platforms: [
        'linux/amd64'
      ]
    }
  }
  dependsOn: [
    registryCreds
  ]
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
        env: {
          ORDER_QUEUE_URI: {
            value: 'amqps://${rabbitMqQueue.properties.host}:${string(rabbitMqQueue.properties.port)}'
          }
          ORDER_QUEUE_USERNAME: {
            value: rabbitMqUsername
          }
          ORDER_QUEUE_PASSWORD: {
            valueFrom: {
              secretKeyRef: {
                secretName: rabbitMqCredentials.name
                key: 'password'
              }
            }
          }
          ORDER_QUEUE_NAME: {
            value: rabbitMqQueue.properties.queue
          }
          ORDER_DB_URI: {
            value: '$(CONNECTION_DOCUMENTDB_CONNECTIONSTRING)&tlsCAFile=/etc/ssl/rds/mongodb/ca.pem'
          }
          ORDER_DB_NAME: {
            value: mongoDb.properties.database
          }
          ORDER_DB_COLLECTION_NAME: {
            value: 'orders'
          }
        }
        volumeMounts: [
          {
            volumeName: 'mongoDbCa'
            mountPath: '/etc/ssl/rds/mongodb'
          }
        ]
        readinessProbe: {
          httpGet: {
            path: '/health'
            port: 3001
          }
          failureThreshold: 3
          initialDelaySeconds: 3
          periodSeconds: 5
        }
        livenessProbe: {
          httpGet: {
            path: '/liveness'
            port: 3001
          }
          failureThreshold: 5
          initialDelaySeconds: 3
          periodSeconds: 3
        }
      }
    }
    connections: {
      documentdb: {
        source: mongoDb.id
      }
    }
    volumes: {
      mongoDbCa: {
        secretName: '${length(mongoDb.name) <= 43 && mongoDb.name == toLower(mongoDb.name) ? mongoDb.name : '${toLower(take(mongoDb.name, 29))}-${uniqueString(mongoDb.name)}'}-mongodb-rds-ca'
      }
    }
  }
}

resource productImage 'Radius.Compute/containerImages@2025-08-01-preview' = {
  name: 'product-service-image'
  properties: {
    environment: environment
    application: aksStoreDemoApp.id
    codeReference: 'src/product-service/Dockerfile#L1'
    build: {
      source: 'git::https://github.com/kachawla/aks-store-demo.git//src/product-service?ref=15755ec3d15344216a9b124a058a9dc677ee6eac'
      platforms: [
        'linux/amd64'
      ]
    }
  }
  dependsOn: [
    registryCreds
  ]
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
        readinessProbe: {
          httpGet: {
            path: '/health'
            port: 3002
          }
          failureThreshold: 3
          initialDelaySeconds: 3
          periodSeconds: 5
        }
        livenessProbe: {
          httpGet: {
            path: '/health'
            port: 3002
          }
          failureThreshold: 5
          initialDelaySeconds: 3
          periodSeconds: 3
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
      platforms: [
        'linux/amd64'
      ]
    }
  }
  dependsOn: [
    registryCreds
  ]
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
        readinessProbe: {
          httpGet: {
            path: '/health'
            port: 8080
          }
          failureThreshold: 3
          initialDelaySeconds: 3
          periodSeconds: 5
        }
        livenessProbe: {
          httpGet: {
            path: '/health'
            port: 8080
          }
          failureThreshold: 5
          initialDelaySeconds: 3
          periodSeconds: 3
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
      platforms: [
        'linux/amd64'
      ]
    }
  }
  dependsOn: [
    registryCreds
  ]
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
        readinessProbe: {
          httpGet: {
            path: '/health'
            port: 8081
          }
          failureThreshold: 3
          initialDelaySeconds: 3
          periodSeconds: 5
        }
        livenessProbe: {
          httpGet: {
            path: '/health'
            port: 8081
          }
          failureThreshold: 5
          initialDelaySeconds: 3
          periodSeconds: 3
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
