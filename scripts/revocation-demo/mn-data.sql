-- SPDX-License-Identifier: Apache-2.0
-- © Crown Copyright 2026. This work has been developed by the National Digital Twin Programme
-- and is legally attributed to the UK's Department for Business, Innovation, Science and Trade (BIST) as the governing entity.

-- Test data for the federator revocation demo (two organisations, producer, product, consumer, subscription). Removed by mn-teardown.sql.
set search_path = mn;
begin;
insert into organisation (name, certificate_automation_enabled, organisation_key)
values ('E2E Producer Org', false, 'E2EP'), ('E2E Consumer Org', false, 'E2EC');

insert into producer (name, description, org_id, active, host, port, tls, idp_client_id)
select 'E2EPRODUCER', 'E2E revocation test producer', id, true, 'localhost', 8089, true, 'E2E_PRODUCER'
from organisation where organisation_key = 'E2EP';

insert into product (name, topic, producer_id, product_type_id, display_name, format, description)
select 'E2ERevocation', 'e2e.revocation', id, 1, 'E2E Revocation', 'RDF', 'E2E revocation test product'
from producer where name = 'E2EPRODUCER';

insert into consumer (name, org_id, idp_client_id, schedule_type, schedule_expression, is_default)
select 'E2ECONSUMER', id, 'E2E_CONSUMER', 'interval', 'PT1M', true
from organisation where organisation_key = 'E2EC';

insert into product_consumer (product_id, consumer_id, granted_ts, validity, schedule_type, schedule_expression, destination)
select p.id, c.id, now(), 7, 'interval', 'PT1M', ''
from product p, consumer c where p.name = 'E2ERevocation' and c.name = 'E2ECONSUMER';

insert into organisation_certificate (organisation_id, subject_dn, serial_number, is_renewable, type, requested_at, issued_at, expires_at)
select id, 'CN=e2e-producer.local', :'producer_serial', false, 'MANUAL', now(), now(), now() + interval '3 days'
from organisation where organisation_key = 'E2EP';
insert into organisation_certificate (organisation_id, subject_dn, serial_number, is_renewable, type, requested_at, issued_at, expires_at)
select id, 'CN=e2e-consumer.local', :'consumer_serial', false, 'MANUAL', now(), now(), now() + interval '3 days'
from organisation where organisation_key = 'E2EC';
commit;

select o.organisation_key, pr.name producer, pr.host, pr.port, p.topic, c.name consumer, pc.schedule_expression
from product_consumer pc join product p on p.id = pc.product_id join producer pr on pr.id = p.producer_id
join consumer c on c.id = pc.consumer_id join organisation o on o.id = pr.org_id
where p.name = 'E2ERevocation';
