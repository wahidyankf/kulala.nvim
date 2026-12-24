import { Client } from './lib/client.js';
import { Response } from './lib/post-request-response.js';
import { Request } from './lib/post-request-api.js';
import { Assert } from './lib/assertions.js';

// The user script runs in this bundle's scope and reads these names as bindings, so each must be declared here.
export const client = Client;
export const response = Response;
export const request = Request;
export const assert = Assert;
