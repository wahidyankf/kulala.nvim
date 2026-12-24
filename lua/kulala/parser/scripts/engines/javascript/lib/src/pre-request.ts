import { Client } from './lib/client.js';
import { Request } from './lib/pre-request-api.js';

// The user script runs in this bundle's scope and reads client and request as bindings, so both must be declared here.
export const client = Client;
export const request = Request;
