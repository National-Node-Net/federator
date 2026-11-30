-- SPDX-License-Identifier: Apache-2.0
-- © Crown Copyright 2026. This work has been developed by the National Digital Twin Programme
-- and is legally attributed to the UK's Department for Business, Innovation, Science and Trade (BIST) as the governing entity.

-- Removes the demo data inserted by mn-data.sql.
set search_path = mn;
begin;
delete from product_consumer where product_id in (select id from product where name = 'E2ERevocation');
delete from product where name = 'E2ERevocation';
delete from consumer where name = 'E2ECONSUMER';
delete from producer where name = 'E2EPRODUCER';
delete from certificate_events where organisation_certificate_id in (
    select oc.id from organisation_certificate oc join organisation o on o.id = oc.organisation_id
    where o.organisation_key in ('E2EP', 'E2EC'));
delete from organisation_certificate where organisation_id in (select id from organisation where organisation_key in ('E2EP', 'E2EC'));
delete from organisation where organisation_key in ('E2EP', 'E2EC');
commit;
