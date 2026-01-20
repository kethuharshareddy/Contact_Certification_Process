public with sharing class LeadTriggerHelper {
    
    //Http callout to external system to fetch related zipcode details
    public static void HttpcalloutForZipCode(List<Lead> newLeads, Map<Id, Lead> oldLeads, Boolean isInsert, Boolean isUpdate) {
        Set<Id> leadsTobeprocessed = new Set<Id>();
        If(isInsert){
            For(Lead l: newLeads){
                If(l.PostalCode != null){
                    leadsTobeprocessed.add(l.id);
                }
            }
        }
        If(isUpdate){
            For(Lead l: newLeads){
                if(l.PostalCode != oldLeads.get(l.id).PostalCode){
                    leadsTobeprocessed.add(l.id);
                }
            }
            
        }
        
        if(leadsTobeprocessed.size() > 0){
            System.enqueueJob(new postalcodeQueueable(leadsTobeprocessed));
        }
        
    }
    
    //auto convert led records when status is marked as qualified
   public static void autoLeadConversion(List<Lead> newLeads, Map<Id,Lead> oldLeads, Boolean isInsert, Boolean isUpdate){
    Set<Id> leadsToBeConverted = new Set<Id>();
    
    For(Lead newLead: newLeads){
        If(isInsert && newLead.status=='Qualified'){
            leadsToBeConverted.add(newLead.Id);
        } else If(isUpdate && newLead.status != oldLeads.get(newLead.id).status && newLead.status == 'Qualified'){
            leadsToBeConverted.add(newLead.Id);
        }
    }
    
    List<Database.leadConvert> leadsConversionList = new List<Database.leadConvert>();
    If(leadsToBeConverted.size() > 0){
        For(Id leadId : leadsToBeConverted){
            Database.leadConvert convertLead = new Database.LeadConvert();
            convertLead.setLeadId(leadId);
            convertLead.setConvertedStatus('Qualified');
            leadsConversionList.add(convertLead);
        }
    }
    
    if(!leadsConversionList.isEmpty()){
        try {
            List<Database.LeadConvertResult> conversionResults = Database.convertLead(leadsConversionList);
            
        } catch(Exception e){
            ErrorHandler.logError(
                'AutoLeadConversionHandler','autoLeadConversion',JSON.serialize(leadsConversionList),null, e
            );
        }
    }
}
    
}