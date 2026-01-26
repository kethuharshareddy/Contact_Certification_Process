public class ContactTriggerHelper {
    public static void filesTobeDeletedFromDropbox(List<Contact> newContacts, Map<Id,Contact> oldContactsMap, Boolean isAfter, Boolean isUpdate){
        List<String> filesToBeDeleted=new List<String>();
        Map<Id,Contact> contactRecordsMap=new Map<Id,Contact>();
        If(isAfter && isUpdate){
            For(Contact con:[select id, name,Status__c, email, DropBox_Id__c, Account.Name, Account.Id from contact where id in :newContacts]){
                If(con.Status__c != oldContactsMap.get(con.id).Status__c && con.Status__c=='Inactive' && con.DropBox_Id__c !=null ){
                    String fileName= con.Name+'_'+con.id+'.pdf';
                    filesToBeDeleted.add(fileName);
                    contactRecordsMap.put(con.Id,con);
                }
            }
        }
        
        if(!filesToBeDeleted.isEmpty()){
            System.enqueueJob(new DropboxBulkDeleteQueueable(filesToBeDeleted, contactRecordsMap));
        }
    }
    
}