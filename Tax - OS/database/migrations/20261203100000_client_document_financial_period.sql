-- Add optional financial reporting period to client document metadata.
ALTER TABLE taxos_prototype.client_documents
  ADD COLUMN financial_period_start date,
  ADD COLUMN financial_period_end date,
  ADD CONSTRAINT client_documents_financial_period_order
    CHECK (
      (financial_period_start IS NULL) = (financial_period_end IS NULL)
      AND (
        financial_period_start IS NULL
        OR financial_period_start <= financial_period_end
      )
    );
